enum GridParse {
    static func size(_ v: CV, _ p: VP) -> TrackSize? {
        switch v {
        case .dim(let n, "fr", _): return n >= 0 ? .fr(n) : nil
        case .ident(let i):
            switch i.asciiLower { case "auto": return .len(.auto); case "min-content": return .len(.minContent); case "max-content": return .len(.maxContent); default: return nil }
        case .function("minmax", let a):
            let s = splitCommas(a)
            guard s.count == 2, s[0].count == 1, s[1].count == 1, let x = size(s[0][0], p), let y = size(s[1][0], p) else { return nil }
            if case .fr = x { return nil }
            if case .minmax = x { return nil }; if case .minmax = y { return nil }; if case .fit = x { return nil }; if case .fit = y { return nil }
            return .minmax(x, y)
        case .function("fit-content", let a):
            let w = words(a)
            guard w.count == 1, let l = p.length(w[0], neg: false) else { return nil }
            return .fit(l)
        default: return p.length(v, neg: false).map { .len($0) }
        }
    }
    static func tracks(_ a: [CV], _ p: VP, nested: Bool = false) -> [TrackItem]? {
        let w = words(a)
        if w.count == 1, w[0].isIdent("none") { return [] }
        if let f = w.first, f.isIdent("subgrid") { return nested ? nil : [.subgrid] }
        var out: [TrackItem] = [], autos = 0
        for v in w {
            if case .block(91, let b) = v {
                let n = words(b).compactMap { if case .ident(let i) = $0 { return i }; return nil as String? }
                guard n.count == words(b).count else { return nil }
                out.append(.names(n))
            } else if case .function("repeat", let b) = v {
                guard !nested, let k = b.firstIndex(of: .comma), let inner = tracks(trimWS(b[(k + 1)...]), p, nested: true), !inner.isEmpty else { return nil }
                let c = trimWS(b[..<k])
                guard c.count == 1 else { return nil }
                if c[0].isIdent("auto-fill") || c[0].isIdent("auto-fit") {
                    autos += 1
                    out.append(c[0].isIdent("auto-fill") ? .autoFill(inner) : .autoFit(inner))
                } else { guard let n = p.integer(c[0]), n > 0 else { return nil }; out.append(.rep(min(n, 1000), inner)) }
            } else { guard let s = size(v, p) else { return nil }; out.append(.size(s)) }
        }
        return autos > 1 || out.isEmpty ? nil : out
    }
    static func areas(_ a: [CV]) -> [[String]]? {
        if a.count == 1, a[0].isIdent("none") { return [] }
        var rows: [[String]] = []
        for v in a {
            guard case .string(let s) = v else { return nil }
            rows.append(s.split(whereSeparator: \.isWhitespace).map { $0.allSatisfy { $0 == "." } ? "." : String($0) })
        }
        guard let n = rows.first?.count, n > 0, rows.allSatisfy({ $0.count == n }) else { return nil }
        return rows
    }
    static func line(_ a: [CV], _ p: VP) -> GridLine? {
        if a.count == 1, a[0].isIdent("auto") { return .auto }
        var span = false, n: Int?, name: String?
        for v in a {
            if v.isIdent("span") { if span { return nil }; span = true } else if let i = p.integer(v) { if n != nil || i == 0 { return nil }; n = i } else if case .ident(let i) = v { if name != nil { return nil }; name = i } else { return nil }
        }
        if a.isEmpty || (n == nil && name == nil) { return nil }
        if span { if (n ?? 1) < 1 { return nil }; return .span(min(n ?? 1, 500), name) }
        return .line(n.map { max(-500, min(500, $0)) } ?? 0, name)
    }
}

enum ImageParse {
    static func shadows(_ a: [CV], _ v: VP, box: Bool) -> [Shadow]? {
        if a.count == 1, a[0].isIdent("none") { return [] }
        var out: [Shadow] = []
        for part in splitCommas(a) {
            var s = Shadow(), l: [Double] = [], hasColor = false
            for x in part {
                if x.isIdent("inset"), box { s.inset = true } else if let p = v.px(x) { l.append(p) } else if let c = v.color(x), !hasColor { s.color = c; hasColor = true } else { return nil }
            }
            guard l.count >= 2, l.count <= (box ? 4 : 3) else { return nil }
            s.x = l[0]; s.y = l[1]
            if l.count > 2 { if l[2] < 0 { return nil }; s.blur = l[2] }
            if l.count > 3 { s.spread = l[3] }
            out.append(s)
        }
        return out
    }
    static func position(_ a: [CV], _ v: VP) -> (Len, Len)? {
        func kw(_ c: CV) -> String? { if case .ident(let i) = c { let l = i.asciiLower; return ["left", "right", "top", "bottom", "center"].contains(l) ? l : nil }; return nil }
        func pc(_ k: String) -> Len { k == "left" || k == "top" ? .pct(0) : k == "center" ? .pct(50) : .pct(100) }
        switch a.count {
        case 1:
            if let k = kw(a[0]) { return k == "top" || k == "bottom" ? (.pct(50), pc(k)) : (pc(k), .pct(50)) }
            return v.length(a[0]).map { ($0, .pct(50)) }
        case 2:
            let k0 = kw(a[0]), k1 = kw(a[1])
            if let k0, let k1 {
                let swap = k0 == "top" || k0 == "bottom" || k1 == "left" || k1 == "right"
                let (x, y) = swap ? (k1, k0) : (k0, k1)
                if x == "top" || x == "bottom" || y == "left" || y == "right" { return nil }
                return (pc(x), pc(y))
            }
            if k0 == "top" || k0 == "bottom" || k1 == "left" || k1 == "right" { return nil }
            guard let x = k0.map(pc) ?? v.length(a[0]), let y = k1.map(pc) ?? v.length(a[1]) else { return nil }
            return (x, y)
        case 4:
            guard let k0 = kw(a[0]), let k1 = kw(a[2]), let l0 = v.length(a[1]), let l1 = v.length(a[3]) else { return nil }
            func off(_ k: String, _ l: Len) -> Len { k == "right" || k == "bottom" ? VP.add(.pct(100), VP.scale(l, -1)) : l }
            if k0 == "left" || k0 == "right" { return (off(k0, l0), off(k1, l1)) }
            return (off(k1, l1), off(k0, l0))
        default: return nil
        }
    }
    static func posAxis(_ a: [CV], _ v: VP, _ s: String, _ e: String) -> Len? {
        if a.count == 1 {
            if a[0].isIdent(s) { return .pct(0) }; if a[0].isIdent(e) { return .pct(100) }; if a[0].isIdent("center") { return .pct(50) }
            return v.length(a[0])
        }
        guard a.count == 2, let l = v.length(a[1]) else { return nil }
        return a[0].isIdent(s) ? l : a[0].isIdent(e) ? VP.add(.pct(100), VP.scale(l, -1)) : nil
    }
    static func bgSize(_ a: [CV], _ v: VP) -> BgSize? {
        if a.count == 1, a[0].isIdent("cover") { return .cover }
        if a.count == 1, a[0].isIdent("contain") { return .contain }
        let l = a.compactMap { $0.isIdent("auto") ? Len.auto : v.length($0, neg: false) }
        guard l.count == a.count, l.count == 1 || l.count == 2 else { return nil }
        return .size(l[0], l.count == 2 ? l[1] : .auto)
    }
    static func bgRepeat(_ a: [CV]) -> [RepeatKind]? {
        let i = a.compactMap { if case .ident(let i) = $0 { return i.asciiLower }; return nil as String? }
        if i == ["repeat-x"] { return [.repeat, .noRepeat] }
        if i == ["repeat-y"] { return [.noRepeat, .repeat] }
        let k = i.compactMap { RepeatKind(rawValue: $0) }
        guard k.count == a.count, k.count == 1 || k.count == 2 else { return nil }
        return [k[0], k.last!]
    }
    static func stops(_ parts: [[CV]], _ v: VP, angular: Bool) -> [ColorStop]? {
        var out: [ColorStop] = []
        func pos(_ c: CV) -> Len? { if angular { if let d = v.angle(c) { return .pct(d / 3.6) }; if case .percent(let p) = c { return .pct(p) }; return nil }; return v.length(c) }
        for p in parts {
            if p.count == 1, let l = pos(p[0]) { out.append(ColorStop(color: .current, pos: l, hint: true)); continue }
            guard let f = p.first, let c = v.color(f), p.count <= 3 else { return nil }
            let l = p.dropFirst().compactMap(pos)
            guard l.count == p.count - 1 else { return nil }
            out.append(ColorStop(color: c, pos: l.first))
            if l.count == 2 { out.append(ColorStop(color: c, pos: l[1])) }
        }
        guard out.count >= 2, !out[0].hint, !out.last!.hint else { return nil }
        return out
    }
    static func image(_ c: CV, _ v: VP) -> ImageValue? {
        if c.isIdent("none") { return ImageValue.none }
        if case .url(let u) = c { return .url(u) }
        guard case .function(let f, let a) = c else { return nil }
        let rep = f.hasPrefix("repeating-"), name = rep ? String(f.dropFirst(10)) : f
        var parts = splitCommas(a).map(words)
        guard let head = parts.first, !head.isEmpty else { return nil }
        switch name {
        case "linear-gradient":
            var ang: Double? = 180, corner: (Int, Int)?
            if let d = head.count == 1 ? v.angle(head[0]) : nil { ang = d; parts.removeFirst() } else if head[0].isIdent("to") {
                var x = 0, y = 0
                for k in head.dropFirst() { if k.isIdent("left") { x = -1 } else if k.isIdent("right") { x = 1 } else if k.isIdent("top") { y = -1 } else if k.isIdent("bottom") { y = 1 } else { return nil } }
                if x == 0 && y == 0 { return nil }
                if x != 0 && y != 0 { corner = (x, y); ang = nil } else { ang = x == 1 ? 90 : x == -1 ? 270 : y == 1 ? 180 : 0 }
                parts.removeFirst()
            }
            return stops(parts, v, angular: false).map { .gradient(.linear(angle: ang, corner: corner, $0), repeating: rep) }
        case "radial-gradient":
            var circle: Bool?, extent = "farthest-corner", size: (Len, Len)?, at: (Len, Len) = (.pct(50), .pct(50))
            if v.color(head[0]) == nil {
                var pre = head
                if let k = head.firstIndex(where: { $0.isIdent("at") }) {
                    guard let p = position(Array(head[(k + 1)...]), v) else { return nil }
                    at = p; pre = Array(head[..<k])
                }
                var l: [Len] = []
                for x in pre {
                    if x.isIdent("circle") { circle = true } else if x.isIdent("ellipse") { circle = false } else if case .ident(let i) = x, i.hasSuffix("-side") || i.hasSuffix("-corner") { extent = i.asciiLower } else if let p = v.length(x, neg: false) { l.append(p) } else { return nil }
                }
                if l.count == 1 { size = (l[0], l[0]); circle = true } else if l.count == 2 { size = (l[0], l[1]); circle = false }
                parts.removeFirst()
            }
            return stops(parts, v, angular: false).map { .gradient(.radial(circle: circle ?? false, extent: extent, size: size, at: at, $0), repeating: rep) }
        case "conic-gradient":
            var from = 0.0, at: (Len, Len) = (.pct(50), .pct(50))
            if head[0].isIdent("from") || head[0].isIdent("at") {
                var i = 0
                if head[0].isIdent("from") { guard head.count > 1, let d = v.angle(head[1]) else { return nil }; from = d; i = 2 }
                if i < head.count { guard head[i].isIdent("at"), let p = position(Array(head[(i + 1)...]), v) else { return nil }; at = p }
                parts.removeFirst()
            }
            return stops(parts, v, angular: true).map { .gradient(.conic(from: from, at: at, $0), repeating: rep) }
        default: return nil
        }
    }
    static func transform(_ a: [CV], _ v: VP) -> [TransformOp]? {
        if a.count == 1, a[0].isIdent("none") { return [] }
        var out: [TransformOp] = []
        for c in a {
            guard case .function(let f, let b) = c else { return nil }
            let args = splitCommas(b).map(words)
            guard args.allSatisfy({ $0.count == 1 }), let f0 = args.first?[0] else { return nil }
            let n = args.compactMap { v.number($0[0]) ?? { if case .percent(let p) = $0 { return p / 100 }; return nil }($0[0]) }
            switch f {
            case "translate", "translatex", "translatey", "translate3d":
                let l = args.compactMap { v.length($0[0]) }
                guard l.count == args.count else { return nil }
                out.append(f == "translatey" ? .translate(.zero, l[0]) : .translate(l[0], l.count > 1 ? l[1] : .zero))
            case "scale", "scalex", "scaley": guard n.count == args.count else { return nil }
                out.append(f == "scalex" ? .scale(n[0], 1) : f == "scaley" ? .scale(1, n[0]) : .scale(n[0], n.count > 1 ? n[1] : n[0]))
            case "rotate", "rotatez": guard let d = v.angle(f0) else { return nil }; out.append(.rotate(d))
            case "skew", "skewx", "skewy":
                let d = args.compactMap { v.angle($0[0]) }
                guard d.count == args.count else { return nil }
                out.append(f == "skewy" ? .skew(0, d[0]) : .skew(d[0], d.count > 1 ? d[1] : 0))
            case "matrix": guard n.count == 6 else { return nil }; out.append(.matrix(n[0], n[1], n[2], n[3], n[4], n[5]))
            default: return nil
            }
        }
        return out
    }
    static func filter(_ a: [CV], _ v: VP) -> [FilterOp]? {
        if a.count == 1, a[0].isIdent("none") { return [] }
        var out: [FilterOp] = []
        for c in a {
            guard case .function(let f, let b) = c else { return nil }
            let w = words(b)
            func amt(_ d: Double) -> Double? {
                if w.isEmpty { return d }
                if case .percent(let p) = w[0] { return max(0, p / 100) }
                return v.number(w[0]).map { max(0, $0) }
            }
            switch f {
            case "blur": if w.isEmpty { out.append(.blur(0)) } else { guard let p = v.px(w[0], neg: false) else { return nil }; out.append(.blur(p)) }
            case "brightness": guard let x = amt(1) else { return nil }; out.append(.brightness(x))
            case "contrast": guard let x = amt(1) else { return nil }; out.append(.contrast(x))
            case "grayscale": guard let x = amt(1) else { return nil }; out.append(.grayscale(min(1, x)))
            case "invert": guard let x = amt(1) else { return nil }; out.append(.invert(min(1, x)))
            case "opacity": guard let x = amt(1) else { return nil }; out.append(.opacity(min(1, x)))
            case "saturate": guard let x = amt(1) else { return nil }; out.append(.saturate(x))
            case "sepia": guard let x = amt(1) else { return nil }; out.append(.sepia(min(1, x)))
            case "hue-rotate": guard let d = w.isEmpty ? 0 : v.angle(w[0]) else { return nil }; out.append(.hue(d))
            case "drop-shadow": guard let s = shadows(b.filter { !$0.isWS }, v, box: false), s.count == 1 else { return nil }; out.append(.drop(s[0]))
            default: return nil
            }
        }
        return out
    }
    static func clip(_ a: [CV], _ v: VP) -> ClipShape? {
        guard a.count == 1, case .function(let f, let b) = a[0] else { return nil }
        let w = words(b)
        switch f {
        case "inset":
            let k = w.firstIndex { $0.isIdent("round") }
            let l = w[..<(k ?? w.count)].compactMap { v.length($0) }, r = k.map { w[($0 + 1)...].compactMap { v.length($0, neg: false) } } ?? []
            guard (1...4).contains(l.count), r.count <= 4 else { return nil }
            return .inset(four(l), r.isEmpty ? [.zero, .zero, .zero, .zero] : four(r))
        case "circle", "ellipse":
            let k = w.firstIndex { $0.isIdent("at") }
            var at: (Len, Len) = (.pct(50), .pct(50))
            if let k { guard let p = position(Array(w[(k + 1)...]), v) else { return nil }; at = p }
            let pre = Array(w[..<(k ?? w.count)])
            let l = pre.compactMap { v.length($0, neg: false) }
            if f == "circle" {
                var e = "closest-side"
                if let x = pre.first, case .ident(let i) = x { e = i.asciiLower }
                return .circle(l.first, e, at.0, at.1)
            }
            return .ellipse(l.first, l.count > 1 ? l[1] : nil, at.0, at.1)
        case "polygon":
            var parts = splitCommas(b).map(words), eo = false
            if let x = parts.first, x.count == 1, x[0].isIdent("evenodd") || x[0].isIdent("nonzero") { eo = x[0].isIdent("evenodd"); parts.removeFirst() }
            let l = parts.flatMap { $0.compactMap { v.length($0) } }
            guard parts.allSatisfy({ $0.count == 2 }), l.count == parts.count * 2, !l.isEmpty else { return nil }
            return .polygon(evenOdd: eo, l)
        default: return nil
        }
    }
    static func four<T>(_ l: [T]) -> [T] {
        switch l.count { case 1: return [l[0], l[0], l[0], l[0]]; case 2: return [l[0], l[1], l[0], l[1]]; case 3: return [l[0], l[1], l[2], l[1]]; default: return Array(l.prefix(4)) }
    }
}
