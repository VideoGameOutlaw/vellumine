/// Computes styles for a document.
final class StyleResolver {
    struct Matched { var decl: Declaration; var key: (Int, Int, Int, Int, Int, Int) ; var origin: Int; var layer: Int }

    let author: StyleSheet
    let viewport: Viewport
    var rem = 16.0
    /// Content box sizes of query containers from the last layout.
    var containerSizes: [ObjectIdentifier: (Double, Double)] = [:]
    var usesContainers = false
    /// Some selector looks at descendants, so a change can restyle ancestors.
    var usesRelational = false
    private struct Index { var byId: [String: [Int]] = [:], byClass: [String: [Int]] = [:], byType: [String: [Int]] = [:], other: [Int] = [] }
    private struct Entry { let rule: StyleRule; let sel: Selector; let origin: Int; let order: Int }
    private var entries: [Entry] = []
    private var index = Index()

    init(author: StyleSheet, viewport: Viewport) {
        self.author = author; self.viewport = viewport
        for (o, sheet) in [UAStyle.sheet, author].enumerated() {
            for r in sheet.rules {
                if case .container? = r.conditions.first(where: { if case .container = $0 { return true }; return false }) { usesContainers = true }
                if o == 1, r.selectors.contains(where: Self.relational) { usesRelational = true }
                for s in r.selectors {
                    let k = entries.count
                    entries.append(Entry(rule: r, sel: s, origin: o, order: k))
                    var placed = false
                    for x in s.parts.last!.simples {
                        if case .id(let i) = x { index.byId[i, default: []].append(k); placed = true; break }
                        if case .cls(let c) = x { index.byClass[c, default: []].append(k); placed = true; break }
                        if case .type(let t) = x { index.byType[t, default: []].append(k); placed = true; break }
                    }
                    if !placed { index.other.append(k) }
                }
            }
        }
    }

    private static func relational(_ s: Selector) -> Bool {
        s.parts.contains { p in p.simples.contains { x in
            switch x {
            case .has, .empty: return true
            case .isList(let l, _), .not(let l): return l.contains(where: relational)
            case .nth(_, _, _, let of, _): return of?.contains(where: relational) ?? false
            default: return false
            }
        } }
    }
    private func baseContext() -> ValueContext { ValueContext(em: 16, rem: rem, vw: viewport.width, vh: viewport.height) }

    static func valid(_ d: Declaration) -> Bool {
        if d.name.hasPrefix("--") { return true }
        if d.value.isEmpty { return false }
        if containsVar(d.value) { return true }
        guard let ex = Shorthand.expand(logicalName(d.name, Properties.initial), d.value) else { return false }
        for (n, v) in ex {
            if Shorthand.isWide(v) != nil { if Properties.table[logicalName(n, Properties.initial)] == nil { return false }; continue }
            guard let p = Properties.table[logicalName(n, Properties.initial)] else { return false }
            var s = Properties.initial
            if !p.parse(v, VP(c: ValueContext()), &s) { return false }
        }
        return true
    }
    static func containsVar(_ a: [CV]) -> Bool {
        a.contains { v in
            switch v {
            case .function(let f, let b): return f == "var" || containsVar(b)
            case .block(_, let b): return containsVar(b)
            default: return false
            }
        }
    }

    /// Maps a flow-relative longhand to the physical one.
    static func logicalName(_ n: String, _ s: ComputedStyle) -> String {
        guard n.contains("inline") || n.contains("block") else { return n == "word-wrap" ? "overflow-wrap" : n }
        let wm = s.inh.writingMode, rtl = s.inh.direction == .rtl
        let block: (String, String) = wm == .horizontal ? ("top", "bottom") : wm == .verticalRL ? ("right", "left") : ("left", "right")
        let inl: (String, String) = wm == .horizontal ? (rtl ? ("right", "left") : ("left", "right")) : (rtl ? ("bottom", "top") : ("top", "bottom"))
        for (axis, pair) in [("inline", inl), ("block", block)] {
            switch n {
            case "\(axis)-size": return (axis == "inline") == (wm == .horizontal) ? "width" : "height"
            case "min-\(axis)-size": return (axis == "inline") == (wm == .horizontal) ? "min-width" : "min-height"
            case "max-\(axis)-size": return (axis == "inline") == (wm == .horizontal) ? "max-width" : "max-height"
            default: break
            }
            for (e, side) in [("start", pair.0), ("end", pair.1)] {
                switch n {
                case "margin-\(axis)-\(e)": return "margin-" + side
                case "padding-\(axis)-\(e)": return "padding-" + side
                case "inset-\(axis)-\(e)": return side
                case "border-\(axis)-\(e)-width": return "border-\(side)-width"
                case "border-\(axis)-\(e)-style": return "border-\(side)-style"
                case "border-\(axis)-\(e)-color": return "border-\(side)-color"
                default: break
                }
            }
        }
        return n
    }

    private func conditionsHold(_ c: [RuleCondition], _ n: Node) -> Bool {
        for k in c {
            switch k {
            case .media(let a):
                if !QueryEval(width: viewport.width, height: viewport.height, print: viewport.print, vp: VP(c: ValueContext(vw: viewport.width, vh: viewport.height))).mediaList(a) { return false }
            case .container(let name, let a):
                var p = n.parent, ok = false
                while let q = p {
                    if let st = q.style, st.containerType != "normal", name == nil || st.containerName == name {
                        if let (w, h) = containerSizes[ObjectIdentifier(q)] {
                            ok = QueryEval(width: w, height: st.containerType == "size" ? h : nil, print: viewport.print, vp: VP(c: ValueContext(em: st.inh.fontSize, rem: rem)), container: true).condition(a) ?? false
                        }
                        break
                    }
                    p = q.parent
                }
                if !ok { return false }
            }
        }
        return true
    }

    private func matchedRules(_ n: Node) -> [(Entry, String?)] {
        var cand = index.other
        if let i = n.id, let l = index.byId[i] { cand += l }
        if let c = n.attr("class") { for k in Set(c.split(whereSeparator: \.isWhitespace)) { if let l = index.byClass[String(k)] { cand += l } } }
        if let l = index.byType[n.name] { cand += l }
        var out: [(Entry, String?)] = []
        for k in cand {
            let e = entries[k]
            if e.sel.matches(n) && conditionsHold(e.rule.conditions, n) { out.append((e, e.sel.pseudo)) }
        }
        return out
    }

    struct Result { var main: ComputedStyle; var pseudos: [String: ComputedStyle] }

    func compute(_ n: Node, parent: ComputedStyle?) -> Result {
        let rules = matchedRules(n)
        func collect(_ pseudo: String?) -> [Matched] {
            var m: [Matched] = []
            for (e, p) in rules where p == pseudo {
                for (i, d) in e.rule.declarations.enumerated() {
                    let imp = d.important
                    // Origin, then style attribute, layer, specificity and order. Important reverses origin and layers.
                    let origin = imp ? 10 - e.origin : e.origin * 2
                    let layer = imp ? -(e.rule.layer == Int.max ? Int.max / 2 : e.rule.layer) : e.rule.layer
                    m.append(Matched(decl: d, key: (origin, 0, layer, e.sel.spec.0 << 40 | e.sel.spec.1 << 20 | e.sel.spec.2, e.order, i), origin: e.origin, layer: e.rule.layer))
                }
            }
            if pseudo == nil {
                for (i, d) in UAStyle.presentational(n).enumerated() { m.append(Matched(decl: d, key: (1, 0, 0, 0, 0, i), origin: 1, layer: -1)) }
                if let st = n.attr("style") {
                    for (i, d) in StyleSheet.declarations(CSSTokenizer.parse(st)).0.enumerated() {
                        m.append(Matched(decl: d, key: (d.important ? 9 : 2, 1, d.important ? 0 : Int.max, 0, 0, i), origin: 1, layer: Int.max))
                    }
                }
            }
            return m.sorted { $0.key < $1.key }
        }
        let main = build(collect(nil), parent: parent, node: n, root: n.parent?.kind == .document)
        var pseudos: [String: ComputedStyle] = [:]
        for p in Set(rules.compactMap(\.1)) { pseudos[p] = build(collect(p), parent: main, node: n, root: false) }
        return Result(main: main, pseudos: pseudos)
    }

    /// A style for an anonymous box.
    static func anonymous(_ parent: ComputedStyle, _ d: Display) -> ComputedStyle {
        var s = ComputedStyle()
        s.inh = parent.inh
        s.display = d
        return s
    }

    private func substitute(_ a: [CV], _ custom: [String: [CV]], _ depth: Int, _ budget: inout Int) -> [CV]? {
        if depth > 24 { return nil }
        var out: [CV] = []
        for v in a {
            budget -= 1
            if budget < 0 { return nil }
            switch v {
            case .function("var", let b):
                let k = b.firstIndex(of: .comma)
                let nm = trimWS(b[..<(k ?? b.count)])
                guard nm.count == 1, case .ident(let name) = nm[0] else { return nil }
                if let val = custom[name] { out += val } else if let k, let f = substitute(trimWS(b[(k + 1)...]), custom, depth + 1, &budget) { out += f } else { return nil }
            case .function(let f, let b): guard let s = substitute(b, custom, depth + 1, &budget) else { return nil }; out.append(.function(f, s))
            case .block(let c, let b): guard let s = substitute(b, custom, depth + 1, &budget) else { return nil }; out.append(.block(c, s))
            default: out.append(v)
            }
        }
        return out
    }
    private func resolveCustom(_ raw: [String: [CV]], into base: [String: [CV]]) -> [String: [CV]] {
        var out = base, state: [String: Int] = [:]
        for k in raw.keys { out[k] = nil }
        var budget = 20000
        func visit(_ k: String) {
            guard let v = raw[k], state[k] == nil else { return }
            state[k] = 1
            var deps: [String] = []
            func find(_ a: [CV]) { for x in a { if case .function(let f, let b) = x { if f == "var", let n = words(b).first, case .ident(let i) = n { deps.append(i) }; find(b) } else if case .block(_, let b) = x { find(b) } } }
            find(v)
            var cyc = false
            for d in deps { if state[d] == 1 { cyc = true; state[d] = 3 } else { visit(d) } }
            if state[k] == 3 { cyc = true }
            if !cyc, let s = substitute(v, out, 0, &budget) { out[k] = s }
            state[k] = cyc ? 3 : 2
        }
        for k in raw.keys.sorted() { visit(k) }
        return out
    }

    private func build(_ m: [Matched], parent: ComputedStyle?, node: Node, root: Bool) -> ComputedStyle {
        var s = ComputedStyle()
        if let parent { s.inh = parent.inh }
        let par = parent ?? Properties.initial
        var raw: [String: [CV]] = [:]
        for x in m where x.decl.name.hasPrefix("--") {
            if let w = Shorthand.isWide(x.decl.value) {
                if w == "initial" { raw[x.decl.name] = nil; s.inh.custom[x.decl.name] = nil } else { raw[x.decl.name] = par.inh.custom[x.decl.name] }
            } else { raw[x.decl.name] = x.decl.value }
        }
        if !raw.isEmpty { s.inh.custom = resolveCustom(raw, into: s.inh.custom) }
        let custom = s.inh.custom
        // Longhand winners, keeping lower levels for `revert`.
        var winners: [String: [(v: [CV], origin: Int, layer: Int, fromVar: Bool)]] = [:]
        var budget = 20000
        var order: [String] = []
        for x in m where !x.decl.name.hasPrefix("--") {
            var v = x.decl.value, fromVar = false
            if Self.containsVar(v) {
                fromVar = true
                v = substitute(v, custom, 0, &budget).map { trimWS($0) } ?? []
            }
            let ex = Shorthand.expand(x.decl.name, v)
            if let ex {
                for (n, lv) in ex {
                    if !fromVar, Shorthand.isWide(lv) == nil, !parses(n, lv) { if Shorthand.groups[x.decl.name] != nil { break }; continue }
                    if winners[n] == nil { order.append(n) } else if let i = order.lastIndex(of: n) { order.remove(at: i); order.append(n) }
                    winners[n, default: []].append((lv, x.origin, x.layer, fromVar))
                }
            } else if fromVar, let g = Shorthand.groups[x.decl.name] {
                for n in g { if winners[n] == nil { order.append(n) }; winners[n, default: []].append(([.ident("unset")], x.origin, x.layer, true)) }
            }
        }
        var ctx = baseContext()
        ctx.em = par.inh.fontSize
        if let (w, h) = nearestContainer(node) { ctx.cqw = w; ctx.cqh = h }
        func apply(_ n: String, _ ctx: ValueContext) {
            guard var l = winners[n] else { return }
            let pn = Self.logicalName(n, s)
            guard let p = Properties.table[pn] else { return }
            while let t = l.popLast() {
                if let w = Shorthand.isWide(t.v) {
                    switch w {
                    case "inherit": p.copy(par, &s)
                    case "initial": p.copy(Properties.initial, &s)
                    case "unset": p.copy(p.inherited ? par : Properties.initial, &s)
                    case "revert": l.removeAll { $0.origin >= t.origin }; if l.isEmpty { p.copy(p.inherited ? par : Properties.initial, &s) }; continue
                    default: l.removeAll { $0.origin == t.origin && $0.layer == t.layer }; if l.isEmpty { p.copy(p.inherited ? par : Properties.initial, &s) }; continue
                    }
                    return
                }
                if pn == "color", t.v.count == 1, t.v[0].isIdent("currentcolor") { p.copy(par, &s); return }
                if p.parse(t.v, VP(c: ctx), &s) { return }
                if t.fromVar { p.copy(p.inherited ? par : Properties.initial, &s); return }
            }
        }
        apply("font-size", ctx)
        ctx.em = s.inh.fontSize
        if root { rem = s.inh.fontSize; ctx.rem = rem }
        ctx.ex = ctx.em / 2; ctx.ch = ctx.em / 2
        for n in ["font-family", "font-weight", "font-style", "direction", "writing-mode", "line-height"] { apply(n, ctx) }
        ctx.lh = s.lineHeightPx ?? ctx.em * 1.2
        if let f = chWidth { ctx.ch = f(s) }
        if let f = exHeight { ctx.ex = f(s) }
        for n in order where !["font-size", "font-family", "font-weight", "font-style", "direction", "writing-mode", "line-height"].contains(n) { apply(n, ctx) }
        fixup(&s, par, root)
        return s
    }
    var chWidth: ((ComputedStyle) -> Double)?
    var exHeight: ((ComputedStyle) -> Double)?

    /// A style from loose declarations, as for page margin boxes.
    func style(_ d: [Declaration], parent: ComputedStyle, node: Node) -> ComputedStyle {
        build(d.enumerated().map { Matched(decl: $1, key: (0, 0, 0, 0, 0, $0), origin: 1, layer: 0) }, parent: parent, node: node, root: false)
    }

    private func nearestContainer(_ n: Node) -> (Double, Double)? {
        if containerSizes.isEmpty { return nil }
        var p = n.parent
        while let q = p { if let st = q.style, st.containerType != "normal", let s = containerSizes[ObjectIdentifier(q)] { return s }; p = q.parent }
        return nil
    }
    private func parses(_ n: String, _ v: [CV]) -> Bool {
        guard let p = Properties.table[Self.logicalName(n, Properties.initial)] else { return false }
        var s = Properties.initial
        return p.parse(v, VP(c: ValueContext()), &s)
    }
    private func fixup(_ s: inout ComputedStyle, _ par: ComputedStyle, _ root: Bool) {
        if s.isOutOfFlow { s.float = .none; s.wasInline = s.display.outer == .inline }
        if s.float != .none || s.isOutOfFlow || root { s.display = Self.blockify(s.display) }
        let parentLaysOut = par.display.inner == .flex || par.display.inner == .grid
        if parentLaysOut && !s.display.isInternalTable { s.display = Self.blockify(s.display); if !s.isOutOfFlow { s.float = .none } } else if parentLaysOut && s.display.outer != .none { s.display = Self.blockify(s.display); s.float = .none }
        if s.overflowX == .visible || s.overflowX == .clip, s.overflowY != .visible && s.overflowY != .clip { s.overflowX = s.overflowX == .visible ? .auto : .hidden }
        if s.overflowY == .visible || s.overflowY == .clip, s.overflowX != .visible && s.overflowX != .clip { s.overflowY = s.overflowY == .visible ? .auto : .hidden }
        if s.inh.textAlign == .matchParent { s.inh.textAlign = par.inh.textAlign }
        if s.inh.writingMode != par.inh.writingMode && s.display == .inline { s.display = Display(outer: .inline, inner: .flowRoot) }
    }
    static func blockify(_ d: Display) -> Display {
        switch d.outer {
        case .none, .contents, .block: return d
        case .inline: return Display(outer: .block, inner: d.inner, listItem: d.listItem)
        default: return .block
        }
    }
}
