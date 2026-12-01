/// A glyph outline as closed contours of quadratic segments in font units, y up.
struct Outline: Sendable {
    enum Op: Sendable { case move(Double, Double), line(Double, Double), quad(Double, Double, Double, Double), close }
    var ops: [Op] = []
}

/// A TrueType font. All reads are bounds checked; missing tables give empty glyphs.
public final class Font: @unchecked Sendable {
    public let family: String, weight: Double, italic: Bool
    let data: [UInt8]
    let unitsPerEm: Double, ascent: Double, descent: Double, lineGap: Double
    let xHeight: Double, capHeight: Double, underlinePos: Double, underlineThick: Double
    let glyphCount: Int
    private let tables: [String: (Int, Int)]
    private let locaLong: Bool, hMetrics: Int
    private let cmap: [UInt32: Int]
    private let kern: [UInt32: Double]
    let advances: [Double]
    private let latinGlyph: [Int]
    let outlines: [Outline]
    let bbox: (Double, Double, Double, Double)

    private static func u16(_ d: [UInt8], _ o: Int) -> Int { o >= 0 && o + 1 < d.count ? Int(d[o]) << 8 | Int(d[o + 1]) : 0 }
    private static func i16(_ d: [UInt8], _ o: Int) -> Int { let v = u16(d, o); return v >= 32768 ? v - 65536 : v }
    private static func u32(_ d: [UInt8], _ o: Int) -> Int { u16(d, o) << 16 | u16(d, o + 2) }

    public init?(data d: [UInt8], family: String, weight: Double = 400, italic: Bool = false) {
        guard d.count > 12, Self.u32(d, 0) == 0x00010000 || Self.u32(d, 0) == 0x74727565 else { return nil }
        self.family = family; self.weight = weight; self.italic = italic; data = d
        var t: [String: (Int, Int)] = [:]
        for i in 0..<min(Self.u16(d, 4), 64) {
            let o = 12 + i * 16
            guard o + 16 <= d.count else { break }
            let off = Self.u32(d, o + 8), len = Self.u32(d, o + 12)
            if off <= d.count { t[String(decoding: d[o..<(o + 4)], as: UTF8.self)] = (off, min(len, d.count - off)) }
        }
        tables = t
        guard let head = t["head"]?.0, let hhea = t["hhea"]?.0, let maxp = t["maxp"]?.0, t["hmtx"] != nil, t["cmap"] != nil else { return nil }
        let upm = Double(Self.u16(d, head + 18))
        guard upm > 0 else { return nil }
        unitsPerEm = upm
        bbox = (Double(Self.i16(d, head + 36)), Double(Self.i16(d, head + 38)), Double(Self.i16(d, head + 40)), Double(Self.i16(d, head + 42)))
        locaLong = Self.u16(d, head + 50) == 1
        ascent = Double(Self.i16(d, hhea + 4)); descent = -Double(Self.i16(d, hhea + 6)); lineGap = Double(Self.i16(d, hhea + 8))
        hMetrics = Self.u16(d, hhea + 34)
        glyphCount = Self.u16(d, maxp + 4)
        if let o = t["OS/2"], o.1 >= 90, Self.u16(d, o.0) >= 2 { xHeight = Double(Self.i16(d, o.0 + 86)); capHeight = Double(Self.i16(d, o.0 + 88)) } else { xHeight = 0; capHeight = 0 }
        if let p = t["post"]?.0 { underlinePos = Double(Self.i16(d, p + 8)); underlineThick = Double(Self.i16(d, p + 10)) } else { underlinePos = -upm / 10; underlineThick = upm / 20 }
        var adv: [Double] = []
        let hm = t["hmtx"]!.0
        for g in 0..<glyphCount { adv.append(Double(Self.u16(d, hm + 4 * min(g, max(0, hMetrics - 1))))) }
        advances = adv
        cmap = Self.readCmap(d, t["cmap"]!.0)
        var lg = [Int](repeating: 0, count: 256)
        for (k, v) in cmap where k < 256 { lg[Int(k)] = v }
        latinGlyph = lg
        kern = Self.readKern(d, t)
        var outs: [Outline] = []
        for g in 0..<glyphCount { outs.append(Self.glyph(d, t, locaLong, g, 0)) }
        outlines = outs
    }

    func glyph(_ c: UInt32) -> Int { c < 256 ? latinGlyph[Int(c)] : cmap[c] ?? 0 }
    func has(_ c: UInt32) -> Bool { glyph(c) != 0 }
    func kerning(_ a: Int, _ b: Int) -> Double { kern.isEmpty ? 0 : kern[UInt32(a) << 16 | UInt32(b)] ?? 0 }
    var chars: [UInt32: Int] { cmap }

    private static func readCmap(_ d: [UInt8], _ base: Int) -> [UInt32: Int] {
        var m: [UInt32: Int] = [:]
        var best = -1, bestFmt = 0
        for i in 0..<min(u16(d, base + 2), 32) {
            let o = base + u32(d, base + 4 + i * 8 + 4), f = u16(d, o)
            if (f == 4 || f == 12) && f > bestFmt { best = o; bestFmt = f }
        }
        if best < 0 { return m }
        if bestFmt == 12 {
            for i in 0..<min(u32(d, best + 12), 5000) {
                let g = best + 16 + i * 12
                let s = u32(d, g), e = u32(d, g + 4), st = u32(d, g + 8)
                if e < s || e - s > 70000 { continue }
                for c in s...e { m[UInt32(c)] = st + c - s }
            }
            return m
        }
        let n = u16(d, best + 6) / 2
        for i in 0..<n {
            let e = u16(d, best + 14 + i * 2), s = u16(d, best + 16 + n * 2 + i * 2)
            let delta = u16(d, best + 16 + n * 4 + i * 2), roff = best + 16 + n * 6 + i * 2, ro = u16(d, roff)
            if s > e || s == 0xFFFF { continue }
            for c in s...e {
                var g = ro == 0 ? c : u16(d, roff + ro + 2 * (c - s))
                if g != 0 || ro == 0 { g = (g + delta) & 0xFFFF }
                if g != 0 { m[UInt32(c)] = g }
            }
        }
        return m
    }
    /// The kern table, or failing that pair adjustments of the GPOS kern feature.
    private static func readKern(_ d: [UInt8], _ t: [String: (Int, Int)]) -> [UInt32: Double] {
        var m: [UInt32: Double] = [:]
        if let k = t["kern"]?.0, u16(d, k) == 0 {
            var o = k + 4
            for _ in 0..<min(u16(d, k + 2), 8) {
                let n = u16(d, o + 6)
                if u16(d, o + 4) & 1 == 1, u16(d, o + 4) >> 8 == 0 {
                    for i in 0..<n { let e = o + 14 + i * 6; m[UInt32(u16(d, e)) << 16 | UInt32(u16(d, e + 2))] = Double(i16(d, e + 4)) }
                }
                o += max(6, u16(d, o + 2))
            }
            return m
        }
        guard let g = t["GPOS"]?.0 else { return m }
        let ll = g + u16(d, g + 8)
        for i in 0..<min(u16(d, ll), 64) {
            let l = ll + u16(d, ll + 2 + i * 2)
            let ty = u16(d, l)
            if ty != 2 && ty != 9 { continue }
            for j in 0..<min(u16(d, l + 4), 64) {
                var s = l + u16(d, l + 6 + j * 2)
                if ty == 9 { if u16(d, s + 2) != 2 { continue }; s += u32(d, s + 4) }
                pairs(d, s, &m)
            }
        }
        return m
    }
    private static func pairs(_ d: [UInt8], _ s: Int, _ m: inout [UInt32: Double]) {
        let cov = coverage(d, s + u16(d, s + 2)), f1 = u16(d, s + 4), f2 = u16(d, s + 6)
        guard f1 & 4 != 0 else { return }
        let n1 = f1.nonzeroBitCount, n2 = f2.nonzeroBitCount, xo = (f1 & 3).nonzeroBitCount * 2
        if u16(d, s) == 1 {
            for (i, g) in cov.enumerated() {
                let ps = s + u16(d, s + 10 + i * 2)
                for k in 0..<u16(d, ps) { let r = ps + 2 + k * (2 + 2 * (n1 + n2)); let key = UInt32(g) << 16 | UInt32(u16(d, r)); if m[key] == nil { m[key] = Double(i16(d, r + 2 + xo)) } }
            }
        } else if u16(d, s) == 2 {
            let c1 = classes(d, s + u16(d, s + 8)), c2 = classes(d, s + u16(d, s + 10)), k2 = u16(d, s + 14), sz = 2 * (n1 + n2)
            var byClass: [Int: [Int]] = [:]
            for (g, c) in c2 { byClass[c, default: []].append(g) }
            for g in cov {
                let a = c1[g] ?? 0
                for b in 1..<max(1, k2) {
                    let v = Double(i16(d, s + 16 + (a * k2 + b) * sz + xo))
                    if v != 0 { for h in byClass[b] ?? [] { let key = UInt32(g) << 16 | UInt32(h); if m[key] == nil { m[key] = v } } }
                }
            }
        }
    }
    private static func coverage(_ d: [UInt8], _ o: Int) -> [Int] {
        if u16(d, o) == 1 { return (0..<u16(d, o + 2)).map { u16(d, o + 4 + $0 * 2) } }
        var r: [Int] = []
        for i in 0..<u16(d, o + 2) { let a = u16(d, o + 4 + i * 6), b = u16(d, o + 6 + i * 6); if a <= b { r += Array(a...b) } }
        return r
    }
    private static func classes(_ d: [UInt8], _ o: Int) -> [Int: Int] {
        var m: [Int: Int] = [:]
        if u16(d, o) == 1 { for i in 0..<u16(d, o + 4) { m[u16(d, o + 2) + i] = u16(d, o + 6 + i * 2) } } else {
            for i in 0..<u16(d, o + 2) { let a = u16(d, o + 4 + i * 6), b = u16(d, o + 6 + i * 6); if a <= b { for g in a...b { m[g] = u16(d, o + 8 + i * 6) } } }
        }
        return m
    }

    private static func glyph(_ d: [UInt8], _ t: [String: (Int, Int)], _ long: Bool, _ g: Int, _ depth: Int) -> Outline {
        var out = Outline()
        guard depth < 6, let (loca, ll) = t["loca"], let (glyf, gl) = t["glyf"] else { return out }
        let sz = long ? 4 : 2
        guard (g + 2) * sz <= ll else { return out }
        let a = long ? u32(d, loca + g * 4) : u16(d, loca + g * 2) * 2, b = long ? u32(d, loca + g * 4 + 4) : u16(d, loca + g * 2 + 2) * 2
        if b <= a || b > gl { return out }
        var p = glyf + a
        let nc = i16(d, p)
        p += 10
        if nc >= 0 {
            var ends: [Int] = []
            for i in 0..<nc { ends.append(u16(d, p + i * 2)) }
            let n = (ends.last ?? -1) + 1
            if n <= 0 || n > 20000 { return out }
            p += nc * 2
            p += 2 + u16(d, p)
            var flags: [UInt8] = []
            while flags.count < n {
                guard p < d.count else { return out }
                let f = d[p]
                p += 1; flags.append(f)
                if f & 8 != 0, p < d.count { for _ in 0..<d[p] { flags.append(f) }; p += 1 }
            }
            func coords(_ short: UInt8, _ same: UInt8) -> [Double] {
                var v = 0, r: [Double] = []
                for i in 0..<n {
                    if flags[i] & short != 0 { guard p < d.count else { break }; v += flags[i] & same != 0 ? Int(d[p]) : -Int(d[p]); p += 1 } else if flags[i] & same == 0 { v += i16(d, p); p += 2 }
                    r.append(Double(v))
                }
                return r
            }
            let xs = coords(2, 16), ys = coords(4, 32)
            guard xs.count == n, ys.count == n else { return out }
            var start = 0
            for e in ends {
                if e < start { continue }
                let c = (start...e).map { (xs[$0], ys[$0], flags[$0] & 1 == 1) }
                start = e + 1
                if c.count < 2 { continue }
                var k = c.firstIndex { $0.2 } ?? -1
                var sx: Double, sy: Double
                if k < 0 { sx = (c[0].0 + c.last!.0) / 2; sy = (c[0].1 + c.last!.1) / 2; k = c.count - 1 } else { sx = c[k].0; sy = c[k].1 }
                out.ops.append(.move(sx, sy))
                var ctrl: (Double, Double)?
                for j in 1...c.count {
                    let q = c[(k + j) % c.count]
                    if q.2 {
                        if let x = ctrl { out.ops.append(.quad(x.0, x.1, q.0, q.1)) } else { out.ops.append(.line(q.0, q.1)) }
                        ctrl = nil
                    } else {
                        if let x = ctrl { out.ops.append(.quad(x.0, x.1, (x.0 + q.0) / 2, (x.1 + q.1) / 2)) }
                        ctrl = (q.0, q.1)
                    }
                }
                if let x = ctrl { out.ops.append(.quad(x.0, x.1, sx, sy)) }
                out.ops.append(.close)
            }
            return out
        }
        for _ in 0..<64 {
            let f = u16(d, p), gi = u16(d, p + 2)
            p += 4
            var dx = 0.0, dy = 0.0
            if f & 1 != 0 { dx = Double(i16(d, p)); dy = Double(i16(d, p + 2)); p += 4 } else if p + 1 < d.count { dx = Double(Int8(bitPattern: d[p])); dy = Double(Int8(bitPattern: d[p + 1])); p += 2 }
            var m = (1.0, 0.0, 0.0, 1.0)
            func f2(_ o: Int) -> Double { Double(i16(d, o)) / 16384 }
            if f & 8 != 0 { m.0 = f2(p); m.3 = m.0; p += 2 } else if f & 64 != 0 { m.0 = f2(p); m.3 = f2(p + 2); p += 4 } else if f & 128 != 0 { m = (f2(p), f2(p + 2), f2(p + 4), f2(p + 6)); p += 8 }
            func tr(_ x: Double, _ y: Double) -> (Double, Double) { (x * m.0 + y * m.2 + dx, x * m.1 + y * m.3 + dy) }
            for op in glyph(d, t, long, gi, depth + 1).ops {
                switch op {
                case .move(let x, let y): let q = tr(x, y); out.ops.append(.move(q.0, q.1))
                case .line(let x, let y): let q = tr(x, y); out.ops.append(.line(q.0, q.1))
                case .quad(let a, let b, let x, let y): let q = tr(a, b), r = tr(x, y); out.ops.append(.quad(q.0, q.1, r.0, r.1))
                case .close: out.ops.append(.close)
                }
            }
            if f & 32 == 0 { break }
        }
        return out
    }
}

/// The installed fonts. Families are matched by name, then by nearest weight and slant.
public struct FontSet: Sendable {
    public private(set) var fonts: [Font] = []
    /// Generic family names and the families they stand for.
    public var aliases: [String: String] = [:]
    let fallback: Font
    public init() { fallback = SquareFont.font; fonts = [fallback] }
    public mutating func add(_ f: Font) { fonts.append(f) }

    func match(_ s: StyleValues.Inherited) -> Font {
        for name in s.family {
            let key = name.asciiLower, target = aliases[key]?.asciiLower ?? key
            var best: Font?, score = Double.infinity
            for f in fonts where f.family.asciiLower == target {
                let d = abs(f.weight - s.weight) + (f.italic != s.italic ? 1000 : 0)
                if d < score { best = f; score = d }
            }
            if let best { return best }
        }
        if let d = aliases["default"], let f = fonts.first(where: { $0.family == d }) { return f }
        return fallback
    }
}
