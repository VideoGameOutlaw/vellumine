/// A length, percentage, calculation or sizing keyword.
indirect enum Len: Equatable, Sendable {
    case auto, none, normal, minContent, maxContent, fitContent, stretch
    case px(Double), pct(Double), calc(Double, Double)
    case min([Len]), max([Len]), clamp(Len, Len, Len), sum([(Double, Len)]), fitFn(Len)

    static func == (a: Len, b: Len) -> Bool {
        switch (a, b) {
        case (.auto, .auto), (.none, .none), (.normal, .normal), (.minContent, .minContent), (.maxContent, .maxContent), (.fitContent, .fitContent), (.stretch, .stretch): return true
        case (.px(let x), .px(let y)), (.pct(let x), .pct(let y)): return x == y
        case (.calc(let x, let y), .calc(let z, let w)): return x == z && y == w
        case (.min(let x), .min(let y)), (.max(let x), .max(let y)): return x == y
        case (.clamp(let x, let y, let z), .clamp(let u, let v, let w)): return x == u && y == v && z == w
        case (.sum(let x), .sum(let y)): return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        case (.fitFn(let x), .fitFn(let y)): return x == y
        default: return false
        }
    }
    static let zero = Len.px(0)
    var isAuto: Bool { self == .auto }
    var isIntrinsic: Bool { switch self { case .minContent, .maxContent, .fitContent, .fitFn, .stretch: return true; default: return false } }
    var hasPercent: Bool {
        switch self {
        case .pct: return true
        case .calc(_, let p): return p != 0
        case .min(let l), .max(let l): return l.contains(where: \.hasPercent)
        case .clamp(let a, let b, let c): return a.hasPercent || b.hasPercent || c.hasPercent
        case .sum(let l): return l.contains { $0.1.hasPercent }
        case .fitFn(let l): return l.hasPercent
        default: return false
        }
    }
    /// The used value against a percentage base; nil for keywords and for percentages of an indefinite base.
    func resolve(_ base: Double?) -> Double? {
        switch self {
        case .px(let v): return v
        case .pct(let p): return base.map { $0 * p / 100 }
        case .calc(let x, let p): if p == 0 { return x }; return base.map { x + $0 * p / 100 }
        case .min(let l): let r = l.compactMap { $0.resolve(base) }; return r.count == l.count ? r.min() : nil
        case .max(let l): let r = l.compactMap { $0.resolve(base) }; return r.count == l.count ? r.max() : nil
        case .clamp(let a, let b, let c):
            guard let x = a.resolve(base), let y = b.resolve(base), let z = c.resolve(base) else { return nil }
            return Swift.max(x, Swift.min(y, z))
        case .sum(let l):
            var t = 0.0
            for (k, v) in l { guard let r = v.resolve(base) else { return nil }; t += k * r }
            return t
        default: return nil
        }
    }
    func get(_ base: Double, _ d: Double = 0) -> Double { resolve(base) ?? d }
}

struct RGBA: Equatable, Sendable {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    static let clear = RGBA(0, 0, 0, 0), black = RGBA(0, 0, 0)
    static func hex(_ v: UInt32) -> RGBA { RGBA(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255) }
    var rgbHex: String {
        func h(_ v: Double) -> String { let s = String(Int((max(0, min(1, v)) * 255).rounded()), radix: 16); return s.count < 2 ? "0" + s : s }
        return "#" + h(r) + h(g) + h(b)
    }
}
enum CSSColor: Equatable, Sendable {
    case current, rgba(RGBA)
    func get(_ cur: RGBA) -> RGBA { if case .rgba(let c) = self { return c }; return cur }
}

/// What a value needs to know to become a computed value.
struct ValueContext: Sendable {
    var em = 16.0, rem = 16.0, vw = 800.0, vh = 600.0, lh = 20.0, ch = 8.0, ex = 8.0
    var cqw: Double?, cqh: Double?
}

enum ColorNames {
    static let map: [String: UInt32] = {
        var m: [String: UInt32] = [:]
        for e in text.split(whereSeparator: \.isWhitespace) { let kv = e.split(separator: ":"); m[String(kv[0])] = UInt32(kv[1], radix: 16)! }
        return m
    }()
    private static let text = """
    aliceblue:f0f8ff antiquewhite:faebd7 aqua:00ffff aquamarine:7fffd4 azure:f0ffff beige:f5f5dc bisque:ffe4c4 black:000000 blanchedalmond:ffebcd
    blue:0000ff blueviolet:8a2be2 brown:a52a2a burlywood:deb887 cadetblue:5f9ea0 chartreuse:7fff00 chocolate:d2691e coral:ff7f50 cornflowerblue:6495ed
    cornsilk:fff8dc crimson:dc143c cyan:00ffff darkblue:00008b darkcyan:008b8b darkgoldenrod:b8860b darkgray:a9a9a9 darkgreen:006400 darkgrey:a9a9a9
    darkkhaki:bdb76b darkmagenta:8b008b darkolivegreen:556b2f darkorange:ff8c00 darkorchid:9932cc darkred:8b0000 darksalmon:e9967a darkseagreen:8fbc8f
    darkslateblue:483d8b darkslategray:2f4f4f darkslategrey:2f4f4f darkturquoise:00ced1 darkviolet:9400d3 deeppink:ff1493 deepskyblue:00bfff dimgray:696969
    dimgrey:696969 dodgerblue:1e90ff firebrick:b22222 floralwhite:fffaf0 forestgreen:228b22 fuchsia:ff00ff gainsboro:dcdcdc ghostwhite:f8f8ff gold:ffd700
    goldenrod:daa520 gray:808080 green:008000 greenyellow:adff2f grey:808080 honeydew:f0fff0 hotpink:ff69b4 indianred:cd5c5c indigo:4b0082 ivory:fffff0
    khaki:f0e68c lavender:e6e6fa lavenderblush:fff0f5 lawngreen:7cfc00 lemonchiffon:fffacd lightblue:add8e6 lightcoral:f08080 lightcyan:e0ffff
    lightgoldenrodyellow:fafad2 lightgray:d3d3d3 lightgreen:90ee90 lightgrey:d3d3d3 lightpink:ffb6c1 lightsalmon:ffa07a lightseagreen:20b2aa
    lightskyblue:87cefa lightslategray:778899 lightslategrey:778899 lightsteelblue:b0c4de lightyellow:ffffe0 lime:00ff00 limegreen:32cd32 linen:faf0e6
    magenta:ff00ff maroon:800000 mediumaquamarine:66cdaa mediumblue:0000cd mediumorchid:ba55d3 mediumpurple:9370db mediumseagreen:3cb371
    mediumslateblue:7b68ee mediumspringgreen:00fa9a mediumturquoise:48d1cc mediumvioletred:c71585 midnightblue:191970 mintcream:f5fffa mistyrose:ffe4e1
    moccasin:ffe4b5 navajowhite:ffdead navy:000080 oldlace:fdf5e6 olive:808000 olivedrab:6b8e23 orange:ffa500 orangered:ff4500 orchid:da70d6
    palegoldenrod:eee8aa palegreen:98fb98 paleturquoise:afeeee palevioletred:db7093 papayawhip:ffefd5 peachpuff:ffdab9 peru:cd853f pink:ffc0cb plum:dda0dd
    powderblue:b0e0e6 purple:800080 rebeccapurple:663399 red:ff0000 rosybrown:bc8f8f royalblue:4169e1 saddlebrown:8b4513 salmon:fa8072 sandybrown:f4a460
    seagreen:2e8b57 seashell:fff5ee sienna:a0522d silver:c0c0c0 skyblue:87ceeb slateblue:6a5acd slategray:708090 slategrey:708090 snow:fffafa
    springgreen:00ff7f steelblue:4682b4 tan:d2b48c teal:008080 thistle:d8bfd8 tomato:ff6347 turquoise:40e0d0 violet:ee82ee wheat:f5deb3 white:ffffff
    whitesmoke:f5f5f5 yellow:ffff00 yellowgreen:9acd32
    """
}

/// Parsers from component values to typed values.
struct VP {
    let c: ValueContext

    func unit(_ v: Double, _ u: String) -> Double? {
        switch u {
        case "px": return v
        case "em": return v * c.em
        case "rem": return v * c.rem
        case "ex": return v * c.ex
        case "ch": return v * c.ch
        case "lh": return v * c.lh
        case "in": return v * 96
        case "cm": return v * 96 / 2.54
        case "mm": return v * 96 / 25.4
        case "q": return v * 96 / 101.6
        case "pt": return v * 96 / 72
        case "pc": return v * 16
        case "vw", "dvw", "svw", "lvw", "vi": return v * c.vw / 100
        case "vh", "dvh", "svh", "lvh", "vb": return v * c.vh / 100
        case "vmin": return v * min(c.vw, c.vh) / 100
        case "vmax": return v * max(c.vw, c.vh) / 100
        case "cqw", "cqi": return v * (c.cqw ?? c.vw) / 100
        case "cqh", "cqb": return v * (c.cqh ?? c.vh) / 100
        default: return nil
        }
    }
    func angle(_ v: CV) -> Double? {
        switch v {
        case .dim(let n, let u, _):
            switch u { case "deg": return n; case "rad": return n * 180 / .pi; case "turn": return n * 360; case "grad": return n * 0.9; default: return nil }
        case .number(0, _, _): return 0
        case .function(let f, let a) where Self.mathFns.contains(f):
            if case .ang(let d)? = math(f, a) { return d }
            return nil
        default: return nil
        }
    }

    // MARK: calc()

    enum M { case num(Double), len(Len), ang(Double) }
    static let mathFns: Set<String> = ["calc", "min", "max", "clamp", "abs", "sign", "round"]

    static func scale(_ l: Len, _ k: Double) -> Len {
        switch l {
        case .px(let x): return .px(x * k)
        case .pct(let x): return .pct(x * k)
        case .calc(let x, let y): return .calc(x * k, y * k)
        default: return .sum([(k, l)])
        }
    }
    static func add(_ a: Len, _ b: Len) -> Len {
        func lin(_ l: Len) -> (Double, Double)? {
            switch l { case .px(let x): return (x, 0); case .pct(let p): return (0, p); case .calc(let x, let p): return (x, p); default: return nil }
        }
        if let x = lin(a), let y = lin(b) {
            if case .px(let p) = a, case .px(let q) = b { return .px(p + q) }
            if case .pct(let p) = a, case .pct(let q) = b { return .pct(p + q) }
            return .calc(x.0 + y.0, x.1 + y.1)
        }
        return .sum([(1, a), (1, b)])
    }
    private func value(_ v: CV, _ depth: Int) -> M? {
        switch v {
        case .number(let n, _, _): return .num(n)
        case .percent(let p): return .len(.pct(p))
        case .dim(let n, let u, _):
            if let a = angle(v) { return .ang(a) }
            return unit(n, u).map { .len(.px($0)) }
        case .ident(let i): switch i.asciiLower { case "pi": return .num(.pi); case "e": return .num(2.718281828459045); case "infinity": return .num(1e9); default: return nil }
        case .block(40, let b): return expr(b, depth + 1)
        case .function(let f, let a) where Self.mathFns.contains(f): return math(f, a, depth + 1)
        default: return nil
        }
    }
    func math(_ f: String, _ a: [CV], _ depth: Int = 0) -> M? {
        if depth > 32 { return nil }
        if f == "calc" { return expr(a, depth) }
        let args = splitCommas(a).compactMap { expr($0, depth) }
        guard args.count == splitCommas(a).count, !args.isEmpty else { return nil }
        let nums = args.compactMap { if case .num(let n) = $0 { return n }; return nil as Double? }
        let lens = args.compactMap { if case .len(let n) = $0 { return n }; return nil as Len? }
        if nums.count == args.count {
            switch f {
            case "min": return .num(nums.min()!)
            case "max": return .num(nums.max()!)
            case "clamp": return nums.count == 3 ? .num(max(nums[0], min(nums[1], nums[2]))) : nil
            case "abs": return .num(abs(nums[0]))
            case "sign": return .num(nums[0] > 0 ? 1 : nums[0] < 0 ? -1 : 0)
            case "round": let s = nums.count > 1 ? nums[1] : 1; return s == 0 ? nil : .num((nums[0] / s).rounded(.toNearestOrAwayFromZero) * s)
            default: return nil
            }
        }
        guard lens.count == args.count else { return nil }
        let px = lens.compactMap { if case .px(let n) = $0 { return n }; return nil as Double? }
        let allPx = px.count == lens.count
        switch f {
        case "min": return .len(allPx ? .px(px.min()!) : .min(lens))
        case "max": return .len(allPx ? .px(px.max()!) : .max(lens))
        case "clamp": guard lens.count == 3 else { return nil }; return .len(allPx ? .px(max(px[0], min(px[1], px[2]))) : .clamp(lens[0], lens[1], lens[2]))
        case "abs": return allPx ? .len(.px(abs(px[0]))) : nil
        case "round": return allPx && px.count == 2 && px[1] != 0 ? .len(.px((px[0] / px[1]).rounded(.toNearestOrAwayFromZero) * px[1])) : nil
        default: return nil
        }
    }
    private func expr(_ a: [CV], _ depth: Int) -> M? {
        if depth > 32 { return nil }
        var terms: [M] = []
        var i = 0
        func skip() { while i < a.count, a[i].isWS { i += 1 } }
        func product() -> M? {
            skip()
            guard i < a.count, var l = value(a[i], depth) else { return nil }
            i += 1
            while true {
                let save = i
                skip()
                guard i < a.count, a[i].isDelim("*") || a[i].isDelim("/") else { i = save; return l }
                let mul = a[i].isDelim("*")
                i += 1; skip()
                guard i < a.count, let r = value(a[i], depth) else { return nil }
                i += 1
                switch (l, r) {
                case (.num(let x), .num(let y)): if !mul && y == 0 { l = .num(0) } else { l = .num(mul ? x * y : x / y) }
                case (.len(let x), .num(let y)): if !mul && y == 0 { return nil }; l = .len(Self.scale(x, mul ? y : 1 / y))
                case (.ang(let x), .num(let y)): l = .ang(mul ? x * y : x / y)
                case (.num(let x), .len(let y)): guard mul else { return nil }; l = .len(Self.scale(y, x))
                case (.num(let x), .ang(let y)): guard mul else { return nil }; l = .ang(x * y)
                default: return nil
                }
            }
        }
        guard let f = product() else { return nil }
        terms.append(f)
        while true {
            let ws = i < a.count && a[i].isWS
            skip()
            if i >= a.count { break }
            let neg = a[i].isDelim("-")
            guard ws, neg || a[i].isDelim("+"), i + 1 < a.count, a[i + 1].isWS else { return nil }
            i += 1
            guard let t = product() else { return nil }
            let k: Double = neg ? -1 : 1
            switch (terms[0], t) {
            case (.num(let x), .num(let y)): terms[0] = .num(x + k * y)
            case (.ang(let x), .ang(let y)): terms[0] = .ang(x + k * y)
            case (.len(let x), .len(let y)): terms[0] = .len(Self.add(x, Self.scale(y, k)))
            default: return nil
            }
        }
        return terms[0]
    }

    // MARK: Basic values

    func number(_ v: CV) -> Double? {
        if case .number(let n, _, _) = v { return n }
        if case .function(let f, let a) = v, Self.mathFns.contains(f), case .num(let n)? = math(f, a) { return n }
        return nil
    }
    func integer(_ v: CV) -> Int? {
        if case .number(let n, let int, _) = v, int, abs(n) < 2e9 { return Int(n) }
        if case .function = v, let n = number(v) { return Int(max(-1e9, min(1e9, n.rounded()))) }
        return nil
    }
    func alpha(_ v: CV) -> Double? {
        if case .percent(let p) = v { return max(0, min(1, p / 100)) }
        return number(v).map { max(0, min(1, $0)) }
    }
    func length(_ v: CV, pct: Bool = true, neg: Bool = true) -> Len? {
        switch v {
        case .number(0, _, _): return .px(0)
        case .percent(let p): return pct && (neg || p >= 0) ? .pct(p) : nil
        case .dim(let n, let u, _): return neg || n >= 0 ? unit(n, u).map { .px(max(-1e7, min(1e7, $0))) } : nil
        case .function(let f, let a) where Self.mathFns.contains(f):
            guard case .len(let l)? = math(f, a) else { return nil }
            if !pct && l.hasPercent { return nil }
            if !neg {
                if case .px(let x) = l { return .px(max(0, x)) }
                if case .calc = l { return .max([l, .px(0)]) }
            }
            return l
        default: return nil
        }
    }
    func px(_ v: CV, neg: Bool = true) -> Double? { length(v, pct: false, neg: neg)?.resolve(nil) }

    func color(_ v: CV) -> CSSColor? {
        switch v {
        case .ident(let i):
            let l = i.asciiLower
            if l == "currentcolor" { return .current }
            if l == "transparent" { return .rgba(.clear) }
            return ColorNames.map[l].map { .rgba(.hex($0)) }
        case .hash(let h, _):
            let d = h.utf8.compactMap { c -> Double? in
                c >= 48 && c <= 57 ? Double(c - 48) : c | 32 >= 97 && c | 32 <= 102 ? Double((c | 32) - 87) : nil
            }
            guard d.count == h.utf8.count else { return nil }
            switch d.count {
            case 3, 4: return .rgba(RGBA(d[0] / 15, d[1] / 15, d[2] / 15, d.count == 4 ? d[3] / 15 : 1))
            case 6, 8: return .rgba(RGBA((d[0] * 16 + d[1]) / 255, (d[2] * 16 + d[3]) / 255, (d[4] * 16 + d[5]) / 255, d.count == 8 ? (d[6] * 16 + d[7]) / 255 : 1))
            default: return nil
            }
        case .function(let f, let a): return colorFn(f, a)
        default: return nil
        }
    }
    private func colorFn(_ f: String, _ a: [CV]) -> CSSColor? {
        if f == "color-mix" { return mix(a) }
        let w = a.filter { !$0.isWS && $0 != .comma && !$0.isDelim("/") }
        guard w.count >= 3, w.count <= 4 else { return nil }
        let al: Double
        if w.count == 4 { guard let x = alpha(w[3]) else { return nil }; al = x } else { al = 1 }
        func n(_ v: CV, _ full: Double) -> Double? {
            if v.isIdent("none") { return 0 }
            if case .percent(let p) = v { return p / 100 * full }
            return number(v)
        }
        func cl(_ x: Double) -> Double { max(0, min(1, x)) }
        switch f {
        case "rgb", "rgba":
            guard let r = n(w[0], 255), let g = n(w[1], 255), let b = n(w[2], 255) else { return nil }
            func q(_ x: Double) -> Double { cl(x.rounded() / 255) }
            return .rgba(RGBA(q(r), q(g), q(b), al))
        case "hsl", "hsla", "hwb":
            guard let h0 = angle(w[0]) ?? number(w[0]), let s = n(w[1], 1).map({ $0 > 1 ? $0 / 100 : $0 }), let l = n(w[2], 1).map({ $0 > 1 ? $0 / 100 : $0 }) else { return nil }
            let h = h0 - (h0 / 360).rounded(.down) * 360
            func hsl(_ k: Double, _ s: Double, _ l: Double) -> Double {
                let k = (k + h / 30).truncatingRemainder(dividingBy: 12)
                return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
            }
            if f == "hwb" {
                if s + l >= 1 { let g = s / (s + l); return .rgba(RGBA(g, g, g, al)) }
                return .rgba(RGBA(hsl(0, 1, 0.5) * (1 - s - l) + s, hsl(8, 1, 0.5) * (1 - s - l) + s, hsl(4, 1, 0.5) * (1 - s - l) + s, al))
            }
            return .rgba(RGBA(cl(hsl(0, cl(s), cl(l))), cl(hsl(8, cl(s), cl(l))), cl(hsl(4, cl(s), cl(l))), al))
        case "oklch", "oklab":
            guard let l = n(w[0], 1), var x = n(w[1], 0.4), var y = f == "oklab" ? n(w[2], 0.4) : (angle(w[2]) ?? number(w[2])) else { return nil }
            if f == "oklch" { let c0 = x, h = y * .pi / 180; x = c0 * Trig.cos(h); y = c0 * Trig.sin(h) }
            return .rgba(Self.oklab(l, x, y, al))
        default: return nil
        }
    }
    static func oklab(_ l: Double, _ a: Double, _ b: Double, _ al: Double) -> RGBA {
        let l0 = l + 0.3963377774 * a + 0.2158037573 * b, m0 = l - 0.1055613458 * a - 0.0638541728 * b, s0 = l - 0.0894841775 * a - 1.2914855480 * b
        let L = l0 * l0 * l0, M = m0 * m0 * m0, S = s0 * s0 * s0
        func g(_ x: Double) -> Double { let x = max(0, min(1, x)); return x <= 0.0031308 ? 12.92 * x : 1.055 * Trig.pow(x, 1 / 2.4) - 0.055 }
        return RGBA(g(4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S), g(-1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S),
            g(-0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S), al)
    }
    private func mix(_ a: [CV]) -> CSSColor? {
        let p = splitCommas(a)
        guard p.count == 3 else { return nil }
        func side(_ x: [CV]) -> (RGBA, Double?)? {
            var col: RGBA?, pc: Double?
            for v in words(x) { if case .percent(let n) = v { pc = n / 100 } else if case .rgba(let k)? = color(v) { col = k } else { return nil } }
            return col.map { ($0, pc) }
        }
        guard let l = side(p[1]), let r = side(p[2]) else { return nil }
        let q = l.1 ?? r.1.map { 1 - $0 } ?? 0.5
        let s = 1 - q, al = l.0.a * q + r.0.a * s
        if al == 0 { return .rgba(.clear) }
        func m(_ x: Double, _ y: Double) -> Double { (x * l.0.a * q + y * r.0.a * s) / al }
        return .rgba(RGBA(m(l.0.r, r.0.r), m(l.0.g, r.0.g), m(l.0.b, r.0.b), al))
    }
}

/// Elementary functions without Foundation.
enum Trig {
    static func sin(_ x: Double) -> Double {
        var t = x - (x / (2 * .pi)).rounded() * 2 * .pi
        if t > .pi / 2 { t = .pi - t } else if t < -.pi / 2 { t = -.pi - t }
        let q = t * t
        var r = -1.0 / 1307674368000
        r = 1.0 / 6227020800 + q * r
        r = -1.0 / 39916800 + q * r
        r = 1.0 / 362880 + q * r
        r = -1.0 / 5040 + q * r
        r = 1.0 / 120 + q * r
        r = -1.0 / 6 + q * r
        return t * (1 + q * r)
    }
    static func cos(_ x: Double) -> Double { sin(x + .pi / 2) }
    static func tan(_ x: Double) -> Double { let c = cos(x); return c == 0 ? 1e12 : sin(x) / c }
    static func atan(_ x: Double) -> Double {
        if x < 0 { return -atan(-x) }
        if x > 1 { return .pi / 2 - atan(1 / x) }
        // Two half-angle steps bring the argument below 0.2.
        let y = x / (1 + (1 + x * x).squareRoot()), z = y / (1 + (1 + y * y).squareRoot()), q = z * z
        var r = 0.0
        for k in stride(from: 21, through: 1, by: -2) { r = (k % 4 == 1 ? 1.0 : -1.0) / Double(k) + q * r }
        return 4 * z * r
    }
    static func atan2(_ y: Double, _ x: Double) -> Double {
        if x > 0 { return atan(y / x) }
        if x < 0 { return y >= 0 ? atan(y / x) + .pi : atan(y / x) - .pi }
        return y > 0 ? .pi / 2 : y < 0 ? -.pi / 2 : 0
    }
    static func log(_ x: Double) -> Double {
        if x <= 0 { return -745 }
        var m = x.significand, e = Double(x.exponent)
        if m > 1.4142135623730951 { m /= 2; e += 1 }
        let t = (m - 1) / (m + 1), q = t * t
        var r = 0.0
        for k in stride(from: 25, through: 1, by: -2) { r = 1 / Double(k) + q * r }
        return 2 * t * r + e * 0.6931471805599453
    }
    static func exp(_ x: Double) -> Double {
        if x < -745 { return 0 }
        if x > 709 { return .infinity }
        let n = (x / 0.6931471805599453).rounded(), f = x - n * 0.6931471805599453
        var r = 1.0
        for k in stride(from: 18, through: 1, by: -1) { r = 1 + f * r / Double(k) }
        return r * Double(sign: .plus, exponent: Int(n), significand: 1)
    }
    static func pow(_ a: Double, _ b: Double) -> Double { a <= 0 ? 0 : exp(b * log(a)) }
}
