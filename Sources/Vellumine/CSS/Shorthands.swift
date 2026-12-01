/// Expands shorthands into longhand component values. Longhands pass through.
enum Shorthand {
    typealias Out = [(String, [CV])]
    static let sides = ["top", "right", "bottom", "left"]
    static let groups: [String: [String]] = {
        var g: [String: [String]] = [
            "margin": sides.map { "margin-" + $0 }, "padding": sides.map { "padding-" + $0 }, "inset": sides,
            "border-width": sides.map { "border-\($0)-width" }, "border-style": sides.map { "border-\($0)-style" }, "border-color": sides.map { "border-\($0)-color" },
            "border": sides.flatMap { s in ["width", "style", "color"].map { "border-\(s)-\($0)" } },
            "border-radius": ["border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius"],
            "overflow": ["overflow-x", "overflow-y"], "flex": ["flex-grow", "flex-shrink", "flex-basis"], "flex-flow": ["flex-direction", "flex-wrap"],
            "gap": ["row-gap", "column-gap"], "grid-gap": ["row-gap", "column-gap"], "place-items": ["align-items", "justify-items"], "place-content": ["align-content", "justify-content"], "place-self": ["align-self", "justify-self"],
            "grid-column": ["grid-column-start", "grid-column-end"], "grid-row": ["grid-row-start", "grid-row-end"],
            "grid-area": ["grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end"],
            "grid-template": ["grid-template-rows", "grid-template-columns", "grid-template-areas"],
            "grid": ["grid-template-rows", "grid-template-columns", "grid-template-areas", "grid-auto-rows", "grid-auto-columns", "grid-auto-flow"],
            "columns": ["column-width", "column-count"], "column-rule": ["column-rule-width", "column-rule-style", "column-rule-color"],
            "background": ["background-image", "background-position-x", "background-position-y", "background-size", "background-repeat", "background-attachment", "background-origin", "background-clip", "background-color"],
            "background-position": ["background-position-x", "background-position-y"], "outline": ["outline-width", "outline-style", "outline-color"],
            "font": ["font-style", "font-weight", "font-size", "line-height", "font-family"], "list-style": ["list-style-type", "list-style-position"],
            "text-decoration": ["text-decoration-line", "text-decoration-style", "text-decoration-color", "text-decoration-thickness"],
        ]
        for s in sides { g["border-" + s] = ["width", "style", "color"].map { "border-\(s)-\($0)" } }
        for k in ["margin", "padding"] { for a in ["inline", "block"] { g["\(k)-\(a)"] = ["\(k)-\(a)-start", "\(k)-\(a)-end"] } }
        for a in ["inline", "block"] {
            g["inset-\(a)"] = ["inset-\(a)-start", "inset-\(a)-end"]
            g["border-\(a)"] = ["start", "end"].flatMap { e in ["width", "style", "color"].map { "border-\(a)-\(e)-\($0)" } }
            for e in ["start", "end"] { g["border-\(a)-\(e)"] = ["width", "style", "color"].map { "border-\(a)-\(e)-\($0)" } }
            for q in ["width", "style", "color"] { g["border-\(a)-\(q)"] = ["border-\(a)-start-\(q)", "border-\(a)-end-\(q)"] }
        }
        return g
    }()
    static let wide: Set<String> = ["inherit", "initial", "unset", "revert", "revert-layer"]

    static func isWide(_ v: [CV]) -> String? {
        if v.count == 1, case .ident(let i) = v[0], wide.contains(i.asciiLower) { return i.asciiLower }
        return nil
    }

    /// nil when the value does not parse.
    static func expand(_ name: String, _ v: [CV]) -> Out? {
        guard let g = groups[name] else { return [(name, v)] }
        if isWide(v) != nil { return g.map { ($0, v) } }
        let w = words(v)
        let none: [CV] = [.ident("none")]
        if w.isEmpty { return nil }
        func pair(_ a: [CV], _ b: [CV]) -> Out { [(g[0], a), (g[1], b)] }
        switch name {
        case "margin", "padding", "inset", "border-width", "border-style", "border-color":
            guard w.count <= 4 else { return nil }
            let f = ImageParse.four(w)
            return zip(g, f).map { ($0, [$1]) }
        case "overflow", "gap", "grid-gap", "margin-inline", "margin-block", "padding-inline", "padding-block", "inset-inline", "inset-block":
            guard w.count <= 2 else { return nil }
            return pair([w[0]], [w.last!])
        case "border-inline-width", "border-inline-style", "border-inline-color", "border-block-width", "border-block-style", "border-block-color":
            guard w.count <= 2 else { return nil }
            return pair([w[0]], [w.last!])
        case "place-items", "place-content", "place-self":
            if w.count == 1 { return pair(w, w) }
            if w.count == 2 { return pair([w[0]], [w[1]]) }
            return nil
        case "border-radius":
            let s = splitSlash(v).map(words)
            guard s.count <= 2, s.allSatisfy({ (1...4).contains($0.count) }) else { return nil }
            let h = ImageParse.four(s[0]), k = ImageParse.four(s.last!)
            return (0..<4).map { (g[$0], [h[$0], .ws, k[$0]]) }
        case "flex":
            if w.count == 1, w[0].isIdent("none") { return zip(g, [num(0), num(0), .ident("auto")]).map { ($0, [$1]) } }
            if w.count == 1, w[0].isIdent("auto") { return zip(g, [num(1), num(1), .ident("auto")]).map { ($0, [$1]) } }
            var n: [CV] = [], b: CV?
            for x in w {
                var isNum = false
                if case .number = x { isNum = true }
                if case .function(let f, _) = x, VP.mathFns.contains(f), VP(c: ValueContext()).number(x) != nil { isNum = true }
                if isNum && n.count < 2 && !(b != nil && n.count == 1 && false) { n.append(x) } else if b == nil { b = x } else { return nil }
            }
            if n.isEmpty && b == nil { return nil }
            return [(g[0], [n.first ?? num(1)]), (g[1], [n.count > 1 ? n[1] : num(1)]), (g[2], [b ?? (n.isEmpty ? .ident("auto") : .percent(0))])]
        case "flex-flow":
            var d: CV = .ident("row"), r: CV = .ident("nowrap")
            for x in w { if case .ident(let i) = x { if i.hasPrefix("row") || i.hasPrefix("column") { d = x } else { r = x } } else { return nil } }
            return pair([d], [r])
        case "grid-column", "grid-row", "grid-area":
            let s = splitSlash(v)
            guard s.count <= (name == "grid-area" ? 4 : 2), s.allSatisfy({ !$0.isEmpty }) else { return nil }
            func custom(_ a: [CV]) -> [CV] { if a.count == 1, case .ident(let i) = a[0], i != "auto" { return a }; return [.ident("auto")] }
            if name != "grid-area" { return pair(s[0], s.count > 1 ? s[1] : custom(s[0])) }
            let cs = s.count > 1 ? s[1] : custom(s[0]), re = s.count > 2 ? s[2] : custom(s[0]), ce = s.count > 3 ? s[3] : custom(cs)
            return [(g[0], s[0]), (g[1], cs), (g[2], re), (g[3], ce)]
        case "grid-template", "grid":
            let rest: Out = name == "grid" ? [("grid-auto-rows", [.ident("auto")]), ("grid-auto-columns", [.ident("auto")]), ("grid-auto-flow", [.ident("row")])] : []
            if w.count == 1, w[0].isIdent("none") { return [(g[0], none), (g[1], none), (g[2], none)] + rest }
            let s = splitSlash(v)
            guard s.count <= 2 else { return nil }
            if w.contains(where: { if case .string = $0 { return true }; return false }) {
                var rows: [CV] = [], areas: [CV] = [], sized = true
                for x in words(s[0]) {
                    if case .string = x { if !sized { rows += [.ident("auto"), .ws] }; areas += [x, .ws]; sized = false } else if case .block(91, _) = x { if !sized { rows += [.ident("auto"), .ws]; sized = true }; rows += [x, .ws] } else { rows += [x, .ws]; sized = true }
                }
                if !sized { rows.append(.ident("auto")) }
                return [(g[0], trimWS(rows)), (g[1], s.count > 1 ? s[1] : none), (g[2], trimWS(areas))] + rest
            }
            if name == "grid" {
                for k in 0..<s.count where s[k].contains(where: { $0.isIdent("auto-flow") }) {
                    let auto = trimWS(s[k].filter { !$0.isIdent("auto-flow") && !$0.isIdent("dense") }), dense = s[k].contains { $0.isIdent("dense") }
                    let flow: [CV] = [.ident(k == 0 ? "row" : "column")] + (dense ? [.ws, .ident("dense")] : [])
                    let a = auto.isEmpty ? [CV.ident("auto")] : auto
                    return k == 0 ? [(g[0], none), (g[1], s[1]), (g[2], none), ("grid-auto-rows", a), ("grid-auto-columns", [.ident("auto")]), ("grid-auto-flow", flow)]
                        : [(g[0], s[0]), (g[1], none), (g[2], none), ("grid-auto-rows", [.ident("auto")]), ("grid-auto-columns", a), ("grid-auto-flow", flow)]
                }
            }
            guard s.count == 2 else { return nil }
            return [(g[0], s[0]), (g[1], s[1]), (g[2], none)] + rest
        case "columns":
            var cw: CV = .ident("auto"), cc: CV = .ident("auto")
            guard w.count <= 2 else { return nil }
            for x in w { if case .number = x { cc = x } else if case .dim = x { cw = x } else if !x.isIdent("auto") { return nil } }
            return pair([cw], [cc])
        case "background-position":
            var xs: [CV] = [], ys: [CV] = []
            for (k, part) in splitCommas(v).enumerated() {
                guard let (x, y) = bgPosition(words(part)) else { return nil }
                if k > 0 { xs.append(.comma); ys.append(.comma) }
                xs += x; ys += y
            }
            return pair(xs, ys)
        case "background": return background(v, g)
        case "font":
            if w.count < 2 { return nil }
            var st: CV = .ident("normal"), wt: CV = .ident("normal"), lh: CV = .ident("normal"), i = 0
            while i < w.count {
                if w[i].isIdent("italic") || w[i].isIdent("oblique") { st = w[i] } else if w[i].isIdent("bold") || w[i].isIdent("bolder") || w[i].isIdent("lighter") { wt = w[i] } else if case .number(let n, _, _) = w[i], n >= 1 { wt = w[i] } else if !w[i].isIdent("normal") && !w[i].isIdent("small-caps") { break }
                i += 1
            }
            guard i < w.count - 1 else { return nil }
            let size = w[i]
            i += 1
            if w[i].isDelim("/") { guard i + 2 < w.count else { return nil }; lh = w[i + 1]; i += 2 }
            guard let k = v.lastIndex(where: { $0 == w[i] }) else { return nil }
            var fam = Array(w[i...])
            _ = k
            fam = fam.flatMap { [$0, .ws] }
            return [(g[0], [st]), (g[1], [wt]), (g[2], [size]), (g[3], [lh]), (g[4], trimWS(fam))]
        case "list-style":
            var t: CV = .ident("disc"), p: CV = .ident("outside")
            for x in w { if x.isIdent("inside") || x.isIdent("outside") { p = x } else if case .url = x { continue } else { t = x } }
            return pair([t], [p])
        case "text-decoration":
            var line: [CV] = [], st: CV = .ident("solid"), col: CV = .ident("currentcolor"), th: CV = .ident("auto")
            for x in w {
                if case .ident(let i) = x {
                    if ["none", "underline", "overline", "line-through"].contains(i.asciiLower) { line.append(x) } else if ["solid", "double", "dotted", "dashed", "wavy"].contains(i.asciiLower) { st = x } else if i.asciiLower == "auto" { th = x } else { col = x }
                } else if case .dim = x { th = x } else { col = x }
            }
            return [(g[0], line.isEmpty ? none : line), (g[1], [st]), (g[2], [col]), (g[3], [th])]
        default:
            if name == "outline" || name == "column-rule" || name.hasPrefix("border") {
                var bw: CV = .ident("medium"), bs: CV = .ident("none"), bc: CV = .ident("currentcolor")
                guard w.count <= 3 else { return nil }
                for x in w {
                    if case .ident(let i) = x, BorderStyle(rawValue: i.asciiLower) != nil { bs = x } else if case .ident(let i) = x, ["thin", "medium", "thick"].contains(i.asciiLower) { bw = x } else if VP(c: ValueContext()).px(x) != nil { bw = x } else { bc = x }
                }
                return g.map { ($0, [$0.hasSuffix("width") ? bw : $0.hasSuffix("style") ? bs : bc]) }
            }
            return nil
        }
    }
    private static func num(_ n: Double) -> CV { .number(n, int: true, signed: false) }

    private static func bgPosition(_ a: [CV]) -> ([CV], [CV])? {
        func isX(_ c: CV) -> Bool { c.isIdent("left") || c.isIdent("right") }
        func isY(_ c: CV) -> Bool { c.isIdent("top") || c.isIdent("bottom") }
        let mid: CV = .ident("center")
        switch a.count {
        case 1: return isY(a[0]) ? ([mid], [a[0]]) : ([a[0]], [mid])
        case 2: return isY(a[0]) || isX(a[1]) ? ([a[1]], [a[0]]) : ([a[0]], [a[1]])
        case 4: return isY(a[0]) ? ([a[2], a[3]], [a[0], a[1]]) : ([a[0], a[1]], [a[2], a[3]])
        case 3: return a[1].isIdent("center") || isY(a[1]) || isX(a[1]) ? ([a[0]], [a[1], a[2]]) : ([a[0], a[1]], [a[2]])
        default: return nil
        }
    }
    private static func background(_ v: [CV], _ g: [String]) -> Out? {
        let layers = splitCommas(v)
        var cols: [[CV]] = Array(repeating: [], count: 8), color: CV = .ident("transparent")
        let p = VP(c: ValueContext())
        for (k, l) in layers.enumerated() {
            var img: CV = .ident("none"), pos: [CV] = [], size: [CV] = [], rep: [CV] = [], att: CV = .ident("scroll"), areas: [CV] = [], slash = false
            for x in words(l) {
                if x.isDelim("/") { slash = true; continue }
                var isImg = false
                if case .url = x { isImg = true }
                if case .function(let f, _) = x, f.hasSuffix("gradient") { isImg = true }
                if isImg || x.isIdent("none") { img = x; slash = false; continue }
                if case .ident(let i) = x {
                    let i = i.asciiLower
                    if ["repeat", "no-repeat", "repeat-x", "repeat-y", "space", "round"].contains(i) { rep += rep.isEmpty ? [x] : [.ws, x]; slash = false; continue }
                    if ["scroll", "fixed", "local"].contains(i) { att = x; slash = false; continue }
                    if ["border-box", "padding-box", "content-box", "text"].contains(i) { areas.append(x); slash = false; continue }
                    if slash, ["auto", "cover", "contain"].contains(i) { size += size.isEmpty ? [x] : [.ws, x]; continue }
                    if ["left", "right", "top", "bottom", "center"].contains(i) { pos.append(x); slash = false; continue }
                }
                if p.length(x) != nil { if slash { size += size.isEmpty ? [x] : [.ws, x] } else { pos.append(x) }; continue }
                if k == layers.count - 1, p.color(x) != nil { color = x; slash = false; continue }
                return nil
            }
            guard let (px, py) = pos.isEmpty ? ([.percent(0)], [.percent(0)]) : bgPosition(pos) else { return nil }
            let vals: [[CV]] = [[img], px, py, size.isEmpty ? [.ident("auto")] : size, rep.isEmpty ? [.ident("repeat")] : rep, [att],
                [areas.first ?? .ident("padding-box")], [areas.last ?? .ident("border-box")]]
            for i in 0..<8 { cols[i] += (k > 0 ? [.comma] : []) + vals[i] }
        }
        return zip(g, cols + [[color]]).map { ($0, $1) }
    }
}
