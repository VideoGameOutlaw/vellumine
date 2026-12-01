/// One longhand: how it parses and how it copies.
struct Property: Sendable {
    let inherited: Bool
    let parse: @Sendable ([CV], VP, inout ComputedStyle) -> Bool
    let copy: @Sendable (ComputedStyle, inout ComputedStyle) -> Void
}

enum Properties {
    typealias KP<T> = WritableKeyPath<StyleValues, T> & Sendable
    static let table: [String: Property] = build()
    static let initial = ComputedStyle()

    private static func build() -> [String: Property] {
        var m: [String: Property] = [:]
        func p<T: Sendable>(_ n: String, _ kp: KP<T>, inh: Bool = false, _ f: @escaping @Sendable ([CV], VP) -> T?) {
            m[n] = Property(inherited: inh, parse: { a, v, s in guard let r = f(words(a), v) else { return false }; s.v[keyPath: kp] = r; return true },
                copy: { from, to in to.v[keyPath: kp] = from.v[keyPath: kp] })
        }
        func one<T: Sendable>(_ n: String, _ kp: KP<T>, inh: Bool = false, _ f: @escaping @Sendable (CV, VP) -> T?) {
            p(n, kp, inh: inh) { a, v in a.count == 1 ? f(a[0], v) : nil }
        }
        func en<T: RawRepresentable & Sendable>(_ n: String, _ kp: KP<T>, inh: Bool = false) where T.RawValue == String {
            one(n, kp, inh: inh) { a, _ in if case .ident(let i) = a { return T(rawValue: i.asciiLower) }; return nil }
        }
        func kw(_ n: String, _ kp: KP<String>, _ allowed: [String], inh: Bool = false) {
            one(n, kp, inh: inh) { a, _ in if case .ident(let i) = a, allowed.contains(i.asciiLower) { return i.asciiLower }; return nil }
        }
        func flag(_ n: String, _ kp: KP<Bool>, _ t: [String], _ f: [String], inh: Bool = false) {
            one(n, kp, inh: inh) { a, _ in
                guard case .ident(let i) = a else { return nil }
                return t.contains(i.asciiLower) ? true : f.contains(i.asciiLower) ? false : nil
            }
        }
        @Sendable func lenAuto(_ a: CV, _ v: VP) -> Len? { a.isIdent("auto") ? .auto : v.length(a) }
        @Sendable func size(_ a: CV, _ v: VP) -> Len? {
            if case .ident(let i) = a {
                switch i.asciiLower {
                case "auto": return .auto
                case "min-content", "-webkit-min-content": return .minContent
                case "max-content", "-webkit-max-content": return .maxContent
                case "fit-content", "-webkit-fit-content": return .fitContent
                case "stretch", "-webkit-fill-available": return .stretch
                default: return nil
                }
            }
            if case .function("fit-content", let b) = a, let x = words(b).first, let l = v.length(x, neg: false) { return .fitFn(l) }
            return v.length(a, neg: false)
        }
        @Sendable func maxSize(_ a: CV, _ v: VP) -> Len? { a.isIdent("none") ? Len.none : a.isIdent("auto") ? nil : size(a, v) }
        @Sendable func bw(_ a: CV, _ v: VP) -> Double? {
            if a.isIdent("thin") { return 1 }; if a.isIdent("medium") { return 3 }; if a.isIdent("thick") { return 5 }
            // Widths snap down to whole pixels, but never below one.
            return v.px(a, neg: false).map { $0 > 0 && $0 < 1 ? 1 : $0.rounded(.down) }
        }

        p("display", \.display) { a, _ in display(a) }
        en("position", \.position); en("float", \.float); en("clear", \.clear)
        one("width", \.width, size); one("height", \.height, size)
        one("min-width", \.minW, size); one("min-height", \.minH, size); one("max-width", \.maxW, maxSize); one("max-height", \.maxH, maxSize)
        flag("box-sizing", \.borderBox, ["border-box"], ["content-box"])
        m["aspect-ratio"] = Property(inherited: false, parse: { a, v, s in
            var w = words(a), auto = false
            if let k = w.firstIndex(where: { $0.isIdent("auto") }) { auto = true; w.remove(at: k) }
            if w.isEmpty { guard auto else { return false }; s.aspect = nil; s.aspectAuto = true; return true }
            let n = w.compactMap { v.number($0) }
            guard n.count == 1 && w.count == 1 || n.count == 2 && w.count == 3 && w[1].isDelim("/") else { return false }
            let r = n.count == 2 ? (n[1] == 0 ? 0 : n[0] / n[1]) : n[0]
            s.aspect = r > 0 ? r : nil; s.aspectAuto = auto
            return true
        }, copy: { f, t in t.aspect = f.aspect; t.aspectAuto = f.aspectAuto })
        one("margin-top", \.mT, lenAuto); one("margin-right", \.mR, lenAuto); one("margin-bottom", \.mB, lenAuto); one("margin-left", \.mL, lenAuto)
        let pad: @Sendable (CV, VP) -> Len? = { $1.length($0, neg: false) }
        one("padding-top", \.pT, pad); one("padding-right", \.pR, pad); one("padding-bottom", \.pB, pad); one("padding-left", \.pL, pad)
        one("border-top-width", \.bwT, bw); one("border-right-width", \.bwR, bw); one("border-bottom-width", \.bwB, bw); one("border-left-width", \.bwL, bw)
        en("border-top-style", \.bsT); en("border-right-style", \.bsR); en("border-bottom-style", \.bsB); en("border-left-style", \.bsL)
        let col: @Sendable (CV, VP) -> CSSColor? = { $1.color($0) }
        one("border-top-color", \.bcT, col); one("border-right-color", \.bcR, col); one("border-bottom-color", \.bcB, col); one("border-left-color", \.bcL, col)
        let rad: @Sendable ([CV], VP) -> [Len]? = { a, v in
            let l = a.compactMap { v.length($0, neg: false) }
            return l.count == a.count && (l.count == 1 || l.count == 2) ? [l[0], l.last!] : nil
        }
        p("border-top-left-radius", \.rTL, rad); p("border-top-right-radius", \.rTR, rad); p("border-bottom-right-radius", \.rBR, rad); p("border-bottom-left-radius", \.rBL, rad)
        one("top", \.top, lenAuto); one("right", \.right, lenAuto); one("bottom", \.bottom, lenAuto); one("left", \.left, lenAuto)
        one("z-index", \.z) { a, v in a.isIdent("auto") ? .some(nil) : v.integer(a).map { .some($0) } }
        en("overflow-x", \.overflowX); en("overflow-y", \.overflowY)
        one("vertical-align", \.valign) { a, v in
            if case .ident(let i) = a {
                switch i.asciiLower {
                case "baseline": return .baseline; case "sub": return .sub; case "super": return .super; case "text-top": return .textTop
                case "text-bottom": return .textBottom; case "middle": return .middle; case "top": return .top; case "bottom": return .bottom
                default: return nil
                }
            }
            return v.length(a).map { .len($0) }
        }
        kw("flex-direction", \.flexDir, ["row", "row-reverse", "column", "column-reverse"]); kw("flex-wrap", \.flexWrap, ["nowrap", "wrap", "wrap-reverse"])
        one("flex-grow", \.grow) { a, v in v.number(a).flatMap { $0 >= 0 ? $0 : nil } }
        one("flex-shrink", \.shrink) { a, v in v.number(a).flatMap { $0 >= 0 ? $0 : nil } }
        m["flex-basis"] = Property(inherited: false, parse: { a, v, s in
            let w = words(a); guard w.count == 1 else { return false }
            if w[0].isIdent("content") { s.basis = .auto; s.basisContent = true; return true }
            guard let l = size(w[0], v) else { return false }
            s.basis = l; s.basisContent = false; return true
        }, copy: { f, t in t.basis = f.basis; t.basisContent = f.basisContent })
        one("order", \.order) { a, v in v.integer(a) }
        for (n, kp) in [("align-items", \StyleValues.alignItems), ("align-self", \.alignSelf), ("align-content", \.alignContent), ("justify-items", \.justifyItems),
            ("justify-self", \.justifySelf), ("justify-content", \.justifyContent)] as [(String, KP<Align>)] { p(n, kp) { a, _ in align(a, n) } }
        let gap: @Sendable (CV, VP) -> Len? = { a, v in a.isIdent("normal") ? .normal : v.length(a, neg: false) }
        one("row-gap", \.rowGap, gap); one("column-gap", \.colGap, gap)
        m["grid-template-columns"] = Property(inherited: false, parse: { a, v, s in guard let t = GridParse.tracks(trimWS(a), v) else { return false }; s.gridCols = t; return true }, copy: { f, t in t.gridCols = f.gridCols })
        m["grid-template-rows"] = Property(inherited: false, parse: { a, v, s in guard let t = GridParse.tracks(trimWS(a), v) else { return false }; s.gridRows = t; return true }, copy: { f, t in t.gridRows = f.gridRows })
        let autoTracks: @Sendable ([CV], VP) -> [TrackSize]? = { a, v in let t = a.compactMap { GridParse.size($0, v) }; return t.count == a.count && !t.isEmpty ? t : nil }
        p("grid-auto-columns", \.autoCols, autoTracks); p("grid-auto-rows", \.autoRows, autoTracks)
        m["grid-auto-flow"] = Property(inherited: false, parse: { a, _, s in
            let ids = words(a).compactMap { if case .ident(let i) = $0 { return i.asciiLower }; return nil as String? }
            guard ids.count == words(a).count, ids.count <= 2, !ids.isEmpty, ids.allSatisfy({ ["row", "column", "dense"].contains($0) }), !(ids.contains("row") && ids.contains("column")) else { return false }
            s.gridFlow = ids.contains("column") ? "column" : "row"; s.gridDense = ids.contains("dense"); return true
        }, copy: { f, t in t.gridFlow = f.gridFlow; t.gridDense = f.gridDense })
        p("grid-template-areas", \.areas) { a, _ in GridParse.areas(a) }
        p("grid-column-start", \.gcs) { a, v in GridParse.line(a, v) }; p("grid-column-end", \.gce) { a, v in GridParse.line(a, v) }
        p("grid-row-start", \.grs) { a, v in GridParse.line(a, v) }; p("grid-row-end", \.gre) { a, v in GridParse.line(a, v) }
        flag("table-layout", \.tableFixed, ["fixed"], ["auto"])
        one("column-count", \.colCount) { a, v in a.isIdent("auto") ? .some(nil) : v.integer(a).flatMap { $0 > 0 ? .some($0) : nil } }
        one("column-width", \.colWidth) { a, v in a.isIdent("auto") ? .auto : v.length(a, pct: false, neg: false) }
        flag("column-fill", \.colFillBalance, ["balance"], ["auto"]); one("column-rule-width", \.colRuleW, bw); en("column-rule-style", \.colRuleS); one("column-rule-color", \.colRuleC, col)
        flag("column-span", \.colSpanAll, ["all"], ["none"])
        one("background-color", \.bgColor, col)
        func list<T: Sendable>(_ n: String, _ kp: KP<[T]>, _ f: @escaping @Sendable ([CV], VP) -> T?) {
            p(n, kp) { a, v in let l = splitCommas(a).compactMap { f($0, v) }; return l.count == splitCommas(a).count && !l.isEmpty ? l : nil }
        }
        list("background-image", \.bgImage) { a, v in a.count == 1 ? ImageParse.image(a[0], v) : nil }
        list("background-position-x", \.bgPosX) { a, v in ImageParse.posAxis(a, v, "left", "right") }
        list("background-position-y", \.bgPosY) { a, v in ImageParse.posAxis(a, v, "top", "bottom") }
        list("background-size", \.bgSize) { a, v in ImageParse.bgSize(a, v) }
        list("background-repeat", \.bgRepeat) { a, _ in ImageParse.bgRepeat(a) }
        list("background-origin", \.bgOrigin) { a, _ in if a.count == 1, case .ident(let i) = a[0], i != "text" { return BoxArea(rawValue: i.asciiLower) }; return nil }
        list("background-clip", \.bgClip) { a, _ in if a.count == 1, case .ident(let i) = a[0] { return BoxArea(rawValue: i.asciiLower) }; return nil }
        list("background-attachment", \.bgFixed) { a, _ in a.count == 1 ? a[0].isIdent("fixed") ? true : a[0].isIdent("scroll") || a[0].isIdent("local") ? false : nil : nil }
        list("background-blend-mode", \.bgBlend) { a, _ in if a.count == 1, case .ident(let i) = a[0] { return BlendMode(rawValue: i.asciiLower) }; return nil }
        p("box-shadow", \.boxShadow) { a, v in ImageParse.shadows(a, v, box: true) }
        p("text-shadow", \.inh.textShadow, inh: true) { a, v in ImageParse.shadows(a, v, box: false) }
        one("opacity", \.opacity) { a, v in v.alpha(a) }
        p("transform", \.transform) { a, v in ImageParse.transform(a, v) }
        m["transform-origin"] = Property(inherited: false, parse: { a, v, s in guard let (x, y) = ImageParse.position(words(a), v) else { return false }; s.originX = x; s.originY = y; return true },
            copy: { f, t in t.originX = f.originX; t.originY = f.originY })
        p("filter", \.filter) { a, v in ImageParse.filter(a, v) }
        en("mix-blend-mode", \.blend); flag("isolation", \.isolate, ["isolate"], ["auto"])
        p("clip-path", \.clipPath) { a, v in a.count == 1 && a[0].isIdent("none") ? .some(nil) : ImageParse.clip(a, v).map { .some($0) } }
        one("outline-width", \.outlineW, bw); en("outline-style", \.outlineS); one("outline-color", \.outlineC, col); one("outline-offset", \.outlineOff) { a, v in v.px(a) }
        p("text-decoration-line", \.decoLine) { a, _ in
            let i = a.compactMap { if case .ident(let i) = $0 { return i.asciiLower }; return nil as String? }
            if i == ["none"] { return [] }
            return i.count == a.count && i.allSatisfy { ["underline", "overline", "line-through"].contains($0) } ? Set(i) : nil
        }
        kw("text-decoration-style", \.decoStyle, ["solid", "double", "dotted", "dashed", "wavy"]); one("text-decoration-color", \.decoColor, col)
        one("text-decoration-thickness", \.decoThick) { a, v in a.isIdent("auto") || a.isIdent("from-font") ? .some(nil) : v.px(a).map { .some($0) } }
        one("text-underline-offset", \.underlineOff) { a, v in a.isIdent("auto") ? .some(nil) : v.px(a).map { .some($0) } }
        m["content"] = Property(inherited: false, parse: { a, _, s in
            let w = words(a)
            if w.count == 1, w[0].isIdent("none") { s.content = nil; s.contentNone = true; return true }
            if w.count == 1, w[0].isIdent("normal") { s.content = nil; s.contentNone = false; return true }
            guard let c = contentList(w) else { return false }
            s.content = c; s.contentNone = false; return true
        }, copy: { f, t in t.content = f.content; t.contentNone = f.contentNone })
        func counter(_ n: String, _ kp: KP<[(String, Int)]>, _ d: Int) {
            p(n, kp) { a, v in
                if a.count == 1, a[0].isIdent("none") { return [] }
                var out: [(String, Int)] = []
                for x in a { if case .ident(let i) = x { out.append((i, d)) } else if let k = v.integer(x), !out.isEmpty { out[out.count - 1].1 = k } else { return nil } }
                return out
            }
        }
        counter("counter-reset", \.counterReset, 0); counter("counter-increment", \.counterInc, 1); counter("counter-set", \.counterSet, 0)
        p("string-set", \.stringSet) { a, _ in
            var out: [(String, [ContentItem])] = []
            for part in splitCommas(a) { guard let f = part.first, case .ident(let n) = f else { return nil }; if n == "none" { continue }; guard let c = contentList(Array(part.dropFirst())) else { return nil }; out.append((n, c)) }
            return out
        }
        let br = ["auto", "avoid", "always", "all", "page", "left", "right", "column", "avoid-page", "avoid-column"]
        kw("break-before", \.breakBefore, br); kw("break-after", \.breakAfter, br); kw("break-inside", \.breakInside, ["auto", "avoid", "avoid-page", "avoid-column"])
        flag("box-decoration-break", \.boxDecoClone, ["clone"], ["slice"])
        kw("unicode-bidi", \.unicodeBidi, ["normal", "embed", "isolate", "bidi-override", "isolate-override", "plaintext"])
        kw("object-fit", \.objectFit, ["fill", "contain", "cover", "none", "scale-down"])
        kw("container-type", \.containerType, ["normal", "size", "inline-size"])
        one("container-name", \.containerName) { a, _ in if case .ident(let i) = a { return i }; return nil }
        one("page", \.page) { a, _ in if case .ident(let i) = a { return i }; return nil }

        // Inherited properties.
        m["color"] = Property(inherited: true, parse: { a, v, s in
            let w = words(a); guard w.count == 1, let c = v.color(w[0]) else { return false }
            if case .rgba(let k) = c { s.inh.color = k }
            return true
        }, copy: { f, t in t.inh.color = f.inh.color })
        p("font-family", \.inh.family, inh: true) { a, _ in
            var out: [String] = []
            for part in splitCommas(a) {
                if part.count == 1, case .string(let s) = part[0] { out.append(s); continue }
                let ids = part.compactMap { if case .ident(let i) = $0 { return i }; return nil as String? }
                if ids.isEmpty || ids.count != part.count { return nil }
                out.append(ids.joined(separator: " "))
            }
            return out
        }
        m["font-size"] = Property(inherited: true, parse: { a, v, s in
            let w = words(a); guard w.count == 1 else { return false }
            if case .ident(let i) = w[0] {
                switch i.asciiLower {
                case "xx-small": s.inh.fontSize = 9; case "x-small": s.inh.fontSize = 10; case "small": s.inh.fontSize = 13; case "medium": s.inh.fontSize = 16
                case "large": s.inh.fontSize = 18; case "x-large": s.inh.fontSize = 24; case "xx-large": s.inh.fontSize = 32; case "xxx-large": s.inh.fontSize = 48
                case "smaller": s.inh.fontSize = v.c.em / 1.2; case "larger": s.inh.fontSize = v.c.em * 1.2
                default: return false
                }
                return true
            }
            guard let l = v.length(w[0], neg: false), let r = l.resolve(v.c.em) else { return false }
            s.inh.fontSize = min(max(0, r), 10000); return true
        }, copy: { f, t in t.inh.fontSize = f.inh.fontSize })
        one("font-weight", \.inh.weight, inh: true) { a, v in
            if a.isIdent("normal") || a.isIdent("lighter") { return 400 }; if a.isIdent("bold") || a.isIdent("bolder") { return 700 }
            return v.number(a).flatMap { $0 >= 1 && $0 <= 1000 ? $0 : nil }
        }
        one("font-style", \.inh.italic, inh: true) { a, _ in a.isIdent("italic") || a.isIdent("oblique") ? true : a.isIdent("normal") ? false : nil }
        one("line-height", \.inh.lineHeight, inh: true) { a, v in
            if a.isIdent("normal") { return .normal }
            if let n = v.number(a) { return n >= 0 ? .number(n) : nil }
            return v.length(a, neg: false).flatMap { $0.resolve(v.c.em) }.map { .px($0) }
        }
        en("text-align", \.inh.textAlign, inh: true); kw("text-align-last", \.inh.alignLast, ["auto", "start", "end", "left", "right", "center", "justify"], inh: true)
        one("text-indent", \.inh.indent, inh: true) { a, v in v.length(a) }
        kw("text-transform", \.inh.transform, ["none", "uppercase", "lowercase", "capitalize"], inh: true)
        en("white-space", \.inh.whiteSpace, inh: true); kw("text-wrap", \.inh.textWrap, ["wrap", "nowrap", "balance", "pretty", "stable"], inh: true)
        kw("word-break", \.inh.wordBreak, ["normal", "break-all", "keep-all", "break-word"], inh: true)
        kw("overflow-wrap", \.inh.overflowWrap, ["normal", "break-word", "anywhere"], inh: true); kw("line-break", \.inh.lineBreak, ["auto", "loose", "normal", "strict", "anywhere"], inh: true)
        one("letter-spacing", \.inh.letterSpacing, inh: true) { a, v in a.isIdent("normal") ? 0 : v.px(a) }
        one("word-spacing", \.inh.wordSpacing, inh: true) { a, v in a.isIdent("normal") ? 0 : v.px(a) }
        en("direction", \.inh.direction, inh: true); en("writing-mode", \.inh.writingMode, inh: true)
        one("list-style-type", \.inh.listType, inh: true) { a, _ in if case .ident(let i) = a { return i.asciiLower }; if case .string(let s) = a { return "\"" + s }; return nil }
        flag("list-style-position", \.inh.listInside, ["inside"], ["outside"], inh: true)
        flag("visibility", \.inh.visible, ["visible"], ["hidden", "collapse"], inh: true)
        flag("border-collapse", \.inh.collapse, ["collapse"], ["separate"], inh: true)
        m["border-spacing"] = Property(inherited: true, parse: { a, v, s in
            let l = words(a).compactMap { v.px($0, neg: false) }
            guard l.count == words(a).count, l.count == 1 || l.count == 2 else { return false }
            s.inh.spacingH = l[0]; s.inh.spacingV = l.last!; return true
        }, copy: { f, t in t.inh.spacingH = f.inh.spacingH; t.inh.spacingV = f.inh.spacingV })
        flag("caption-side", \.inh.captionBottom, ["bottom"], ["top"], inh: true); flag("empty-cells", \.inh.hideEmpty, ["hide"], ["show"], inh: true)
        one("orphans", \.inh.orphans, inh: true) { a, v in v.integer(a).flatMap { $0 > 0 ? $0 : nil } }
        one("widows", \.inh.widows, inh: true) { a, v in v.integer(a).flatMap { $0 > 0 ? $0 : nil } }
        p("quotes", \.inh.quotes, inh: true) { a, _ in
            if a.count == 1, a[0].isIdent("none") { return [] }
            if a.count == 1, a[0].isIdent("auto") { return ["\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}"] }
            let s = a.compactMap { if case .string(let s) = $0 { return s }; return nil as String? }
            return s.count == a.count && s.count % 2 == 0 ? s : nil
        }
        one("tab-size", \.inh.tabSize, inh: true) { a, v in v.number(a) }
        return m
    }

    static func display(_ a: [CV]) -> Display? {
        let ids = a.compactMap { if case .ident(let i) = $0 { return i.asciiLower }; return nil as String? }
        guard ids.count == a.count, !ids.isEmpty else { return nil }
        if ids.count == 1 {
            switch ids[0] {
            case "none": return Display.none
            case "contents": return Display(outer: .contents, inner: .flow)
            case "block": return .block
            case "inline": return .inline
            case "flow-root": return Display(outer: .block, inner: .flowRoot)
            case "inline-block": return Display(outer: .inline, inner: .flowRoot)
            case "list-item": return Display(outer: .block, inner: .flow, listItem: true)
            case "flex", "-webkit-flex": return Display(outer: .block, inner: .flex)
            case "inline-flex": return Display(outer: .inline, inner: .flex)
            case "grid": return Display(outer: .block, inner: .grid)
            case "inline-grid": return Display(outer: .inline, inner: .grid)
            case "table": return Display(outer: .block, inner: .table)
            case "inline-table": return Display(outer: .inline, inner: .table)
            case "table-row-group": return Display(outer: .rowGroup, inner: .flow)
            case "table-header-group": return Display(outer: .headerGroup, inner: .flow)
            case "table-footer-group": return Display(outer: .footerGroup, inner: .flow)
            case "table-row": return Display(outer: .row, inner: .flow)
            case "table-cell": return Display(outer: .cell, inner: .flowRoot)
            case "table-column": return Display(outer: .column, inner: .flow)
            case "table-column-group": return Display(outer: .columnGroup, inner: .flow)
            case "table-caption": return Display(outer: .caption, inner: .flowRoot)
            default: return nil
            }
        }
        var d = Display.block, seen = 0
        for i in ids {
            switch i {
            case "block": d.outer = .block; case "inline": d.outer = .inline
            case "flow": d.inner = .flow; case "flow-root": d.inner = .flowRoot; case "flex": d.inner = .flex; case "grid": d.inner = .grid; case "table": d.inner = .table
            case "list-item": d.listItem = true
            default: return nil
            }
            seen += 1
        }
        return seen <= 3 ? d : nil
    }
    static func align(_ a: [CV], _ prop: String) -> Align? {
        var ids = a.compactMap { if case .ident(let i) = $0 { return i.asciiLower }; return nil as String? }
        guard ids.count == a.count, !ids.isEmpty else { return nil }
        var safe = false
        if ids[0] == "safe" || ids[0] == "unsafe" { safe = ids[0] == "safe"; ids.removeFirst() }
        if ids.first == "legacy" { ids.removeFirst(); if ids.isEmpty { return Align(kind: .normal) } }
        if ids == ["first", "baseline"] { ids = ["baseline"] }
        if ids == ["last", "baseline"] { ids = ["last-baseline"] }
        guard ids.count == 1, let k = AlignKind(rawValue: ids[0]) else { return nil }
        let content = prop.hasSuffix("content")
        switch k {
        case .auto: if !prop.hasSuffix("self") { return nil }
        case .spaceAround, .spaceBetween, .spaceEvenly: if !content { return nil }
        case .selfStart, .selfEnd: if content { return nil }
        case .left, .right: if prop.hasPrefix("align") { return nil }
        case .baseline, .lastBaseline: if prop == "justify-content" { return nil }
        default: break
        }
        return Align(kind: k, safe: safe)
    }
    static func contentList(_ w: [CV]) -> [ContentItem]? {
        var out: [ContentItem] = []
        for v in w {
            switch v {
            case .string(let s): out.append(.text(s))
            case .ident(let i):
                switch i.asciiLower { case "open-quote": out.append(.openQuote); case "close-quote": out.append(.closeQuote)
                case "no-open-quote": out.append(.noOpenQuote); case "no-close-quote": out.append(.noCloseQuote); default: return nil }
            case .function(let f, let a):
                let args = splitCommas(a)
                func id(_ k: Int) -> String? { if k < args.count, args[k].count == 1 { if case .ident(let i) = args[k][0] { return i }; if case .string(let s) = args[k][0] { return s } }; return nil }
                switch f {
                case "attr": guard let n = id(0) else { return nil }; out.append(.attr(n))
                case "counter": guard let n = id(0) else { return nil }; out.append(.counter(n, id(1) ?? "decimal"))
                case "counters": guard let n = id(0), let s = id(1) else { return nil }; out.append(.counters(n, s, id(2) ?? "decimal"))
                case "string": guard let n = id(0) else { return nil }; out.append(.string(n))
                case "content": out.append(.string("\u{1}"))
                default: return nil
                }
            default: return nil
            }
        }
        return out
    }
}
