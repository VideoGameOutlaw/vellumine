/// Builds the deterministic test font: every visible character is a full em square with ascent 0.8 and descent 0.2.
public enum SquareFont {
    public static let family = "Vellumine Square"
    static let font = Font(data: bytes(), family: family)!

    /// A complete TrueType file.
    public static func bytes() -> [UInt8] {
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func u32(_ v: Int) -> [UInt8] { u16(v >> 16 & 0xFFFF) + u16(v & 0xFFFF) }
        func w(_ v: [Int]) -> [UInt8] { v.flatMap { u16($0 & 0xFFFF) } }
        // Glyphs: 0 .notdef square, 1 space, 2 square, 3 zero width.
        let box: [UInt8] = w([1, 0, -200, 1000, 800, 3, 0, 0x0101, 0x0101, 0, 0, 1000, 0, -200, 1000, 0, -1000])
        let glyf = box + box
        let off = [0, box.count, box.count, box.count * 2, box.count * 2]
        let loca = off.flatMap { u32($0) }
        let hmtx = w([1000, 0, 1000, 0, 1000, 0, 0, 0])
        // Everything in the basic plane is a square, except spaces and joiners.
        let ranges: [(Int, Int, Int)] = [(0x20, 0x20, 1), (0x21, 0x7E, 2), (0xA0, 0xA0, 1), (0xA1, 0x200A, 2), (0x200B, 0x200F, 3), (0x2010, 0x2027, 2), (0x2028, 0x202E, 3), (0x202F, 0x205F, 2),
            (0x2060, 0x206F, 3), (0x2070, 0xFDFF, 2), (0xFE10, 0xFEFE, 2), (0xFEFF, 0xFEFF, 3), (0xFF01, 0xFFEF, 2)]
        // The map has format 4. Its segments point into one shared array of constant glyph ids.
        var ends: [UInt8] = [], starts: [UInt8] = [], deltas: [UInt8] = [], roffs: [UInt8] = []
        var ids: [UInt8] = []
        let maxLen = 4096
        var split: [(Int, Int, Int)] = []
        for (a, b, g) in ranges { var s = a; while s <= b { let e = min(b, s + maxLen - 1); split.append((s, e, g)); s = e + 1 } }
        let segs = split.count + 1
        let blocks = [1: 0, 2: 1, 3: 1 + maxLen]
        ids = w([1]) + w([Int](repeating: 2, count: maxLen))
        ids += w([Int](repeating: 3, count: 16))
        for (i, (a, b, g)) in split.enumerated() {
            ends += u16(b); starts += u16(a); deltas += u16(0)
            roffs += u16(2 * (segs - i) + 2 * blocks[g]!)
        }
        ends += u16(0xFFFF); starts += u16(0xFFFF); deltas += u16(1); roffs += u16(0)
        let seg2 = segs * 2
        var sr = 2, es = 0
        while sr * 2 <= seg2 { sr *= 2; es += 1 }
        var body = w([0, seg2, sr, es, seg2 - sr])
        for part in [ends, u16(0), starts, deltas, roffs, ids] { body += part }
        var cmap = w([0, 1, 3, 1, 0, 12, 4, body.count + 4])
        cmap += body
        let head = w([1, 0, 1, 0, 0, 0, 0x5F0F, 0x3CF5, 3, 1000, 0, 0, 0, 0, 0, 0, 0, 0, 0, -200, 1000, 800, 0, 8, 2, 1, 0])
        let hhea = w([1, 0, 800, -200, 0, 1000, 0, 0, 1000, 1, 0, 0, 0, 0, 0, 0, 0, 4])
        let maxp = w([1, 0, 4, 4, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0])
        var os2 = w([4, 1000, 400, 5, 0, 650, 600, 0, 75, 650, 600, 0, 350, 50, 300, 0, 0, 0, 0, 0, 0])
        os2 += w([0, 1, 0, 0, 0, 0, 0, 0])
        os2 += Array("VELL".utf8)
        os2 += w([64, 0x20, 0xFFEF, 800, -200, 0, 800, 200, 0, 1, 0, 0, 800, 800, 0, 0x20, 1])
        let post = w([3, 0, 0, 0, -100, 50, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0])
        func name(_ id: Int, _ s: String) -> (Int, [UInt8]) { (id, s.utf16.flatMap { u16(Int($0)) }) }
        let names = [name(1, family), name(2, "Regular"), name(4, family), name(6, "VellumineSquare")]
        var nrec: [UInt8] = [], ndat: [UInt8] = []
        for (id, d) in names { nrec += w([3, 1, 0x409, id, d.count, ndat.count]); ndat += d }
        var nameT = w([0, names.count, 6 + nrec.count])
        nameT += nrec
        nameT += ndat
        let tables: [(String, [UInt8])] = [("OS/2", os2), ("cmap", cmap), ("glyf", glyf), ("head", head), ("hhea", hhea), ("hmtx", hmtx), ("loca", loca), ("maxp", maxp), ("name", nameT), ("post", post)]
        return assemble(tables)
    }
    static func assemble(_ tables: [(String, [UInt8])]) -> [UInt8] {
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func u32(_ v: Int) -> [UInt8] { u16(v >> 16 & 0xFFFF) + u16(v & 0xFFFF) }
        func sum(_ d: [UInt8]) -> UInt32 {
            var s: UInt32 = 0
            for i in stride(from: 0, to: d.count, by: 4) { var w: UInt32 = 0; for k in 0..<4 { w = w << 8 | UInt32(i + k < d.count ? d[i + k] : 0) }; s = s &+ w }
            return s
        }
        var p = 1, e = 0
        while p * 2 <= tables.count { p *= 2; e += 1 }
        var dir: [UInt8] = [tables.count, p * 16, e, (tables.count - p) * 16].flatMap { u16($0) }
        dir.insert(contentsOf: u32(0x10000), at: 0)
        var body: [UInt8] = []
        let base = 12 + tables.count * 16
        var headAt = -1
        for (n, d) in tables {
            if n == "head" { headAt = base + body.count }
            dir += Array(n.utf8)
            dir += [Int(sum(d)), base + body.count, d.count].flatMap { u32($0) }
            body += d
            while body.count % 4 != 0 { body.append(0) }
        }
        var f = dir + body
        if headAt >= 0 {
            let adj = 0xB1B0AFBA &- sum(f)
            f.replaceSubrange((headAt + 8)..<(headAt + 12), with: u32(Int(adj)))
        }
        return f
    }
}
