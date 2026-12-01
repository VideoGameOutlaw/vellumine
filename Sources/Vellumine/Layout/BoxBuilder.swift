/// Generates the box tree from styled nodes.
final class BoxBuilder {
    let resolver: StyleResolver
    let images: (String) -> Bitmap?
    private var counters: [String: [(Int, Int)]] = [:]
    private var quoteDepth = 0
    private(set) var boxes: [ObjectIdentifier: Box] = [:]
    var footnotes: [Box] = []
    /// The builder of the last layout, whose clean boxes may be used again.
    var previous: BoxBuilder?
    private var depth = 0, dirtyRegion = false
    static let maxDepth = 220

    init(_ r: StyleResolver, images: @escaping (String) -> Bitmap?) { resolver = r; self.images = images }

    func build(_ doc: Node) -> Box? {
        guard let root = doc.children.first(where: \.isElement) else { return nil }
        let icb = Box(.block, nil, { var s = ComputedStyle(); s.display = Display(outer: .block, inner: .flowRoot); return s }())
        element(root, parentStyle: nil, into: icb)
        fix(icb)
        previous = nil
        return icb
    }

    /// Counter or quote state was touched, so boxes built meanwhile depend on what came before them.
    private var touched = false

    /// A clean element keeps its box from the last build, with everything laid out inside it.
    private func reuse(_ n: Node, into parent: Box) -> Bool {
        guard let p = previous, !dirtyRegion, !n.styleDirty, !n.childDirty, let b = p.boxes[ObjectIdentifier(n)], b.kind == .block || b.kind == .replaced,
            !b.ordinal, !b.style.display.isInternalTable, b.continuations.isEmpty, b.style.float != .footnote else { return false }
        b.kept = true
        b.walk { x in if let k = x.node, x.kind != .text { if boxes[ObjectIdentifier(k)] == nil { boxes[ObjectIdentifier(k)] = x } } }
        parent.append(b)
        return true
    }
    private func element(_ n: Node, parentStyle: ComputedStyle?, into parent: Box) {
        if reuse(n, into: parent) { return }
        let outer = touched
        touched = false
        defer { touched = touched || outer }
        // A changed node can change the style of its siblings and of everything below them.
        let region = dirtyRegion
        defer { dirtyRegion = region }
        if previous != nil, n.styleDirty || n.children.contains(where: \.styleDirty) { dirtyRegion = true }
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxDepth { return }
        let r = resolver.compute(n, parent: parentStyle)
        var s = r.main
        n.style = s
        n.styleDirty = false; n.childDirty = false
        if s.display.outer == .none { return }
        if n.parent?.kind == .document, s.display.outer == .contents { s.display = .block }
        enter(s, at: depth)
        defer { leave(depth) }
        if s.display.outer == .contents {
            if let b = r.pseudos["before"] { pseudo(b, n, "before", into: parent) }
            for c in n.children { child(c, s, into: parent) }
            if let a = r.pseudos["after"] { pseudo(a, n, "after", into: parent) }
            return
        }
        if n.name == "br" {
            let b = Box(.br, n, s)
            parent.append(b); boxes[ObjectIdentifier(n)] = b
            return
        }
        let outerVertical = parentStyle.map { $0.inh.writingMode != .horizontal } ?? false
        let vertical = s.inh.writingMode != .horizontal && !outerVertical && s.display.outer != .inline || s.inh.writingMode != .horizontal && !outerVertical && s.display.inner != .flow
        if outerVertical && s.inh.writingMode != .horizontal { s = s.transposed() }
        let replaced = ["img", "canvas", "video", "iframe", "embed", "textarea", "select", "svg"].contains(n.name)
        let box = Box(replaced ? .replaced : s.display.outer == .inline && s.display.inner == .flow ? .inline : .block, n, s)
        boxes[ObjectIdentifier(n)] = box
        if replaced {
            switch n.name {
            case "img":
                if let u = n.attr("src"), let i = images(u) { box.image = i; box.natural = (Double(i.width), Double(i.height)) } else { box.natural = (0, 0) }
            case "canvas", "video", "iframe", "svg":
                func a(_ k: String) -> Double? { n.attr(k).flatMap { Double($0) } }
                box.natural = (a("width") ?? 300, a("height") ?? 150)
            default: box.natural = (0, 0)
            }
            parent.append(box)
            return
        }
        if n.name == "td" || n.name == "th" {
            box.colSpan = max(1, min(1000, Int(n.attr("colspan") ?? "") ?? 1))
            box.rowSpan = max(0, min(65534, Int(n.attr("rowspan") ?? "") ?? 1))
        }
        if n.name == "col" || n.name == "colgroup" { box.colSpan = max(1, min(1000, Int(n.attr("span") ?? "") ?? 1)) }
        if s.display.listItem { marker(box, n, s, r.pseudos["marker"]) }
        if let b = r.pseudos["before"] { pseudo(b, n, "before", into: box) }
        for c in n.children { child(c, s, into: box) }
        if let a = r.pseudos["after"] { pseudo(a, n, "after", into: box) }
        if vertical {
            // The contents of a vertical root live in a box of their own.
            let inner = Box(.block, nil, StyleResolver.anonymous(s, Display(outer: .block, inner: s.display.inner == .flow ? .flowRoot : s.display.inner)))
            inner.isAnonymous = true
            for k in box.children { inner.append(k) }
            box.children = []
            box.append(inner); box.vertical = inner
        }
        if s.float == .footnote {
            // A footnote leaves a numbered call behind and moves to the foot of the page.
            let k = footnotes.count + 1
            var cs = StyleResolver.anonymous(parent.style, .inline)
            cs.valign = .super; cs.inh.fontSize *= 0.7; cs.inh.lineHeight = .px(0)
            let call = Box(.inline, nil, cs)
            let t = Box(.text, nil, cs)
            t.text = String(k).unicodeScalars.map(\.value)
            call.append(t); call.markerText = "footnote\(k)"
            parent.append(call)
            let num = Box(.text, nil, s)
            num.text = (String(k) + "\u{A0}\u{A0}").unicodeScalars.map(\.value)
            num.parent = box; box.children.insert(num, at: 0)
            fix(box)
            footnotes.append(box)
            return
        }
        box.ordinal = touched
        parent.append(box)
    }
    private func child(_ c: Node, _ s: ComputedStyle, into box: Box) {
        switch c.kind {
        case .element: element(c, parentStyle: s, into: box)
        case .text:
            c.styleDirty = false
            let t = Box(.text, c, StyleResolver.anonymous(s, .inline))
            t.text = transformed(c.name, s.inh.transform)
            box.append(t)
        default: break
        }
    }
    private func transformed(_ s: String, _ t: String) -> [UInt32] {
        switch t {
        case "uppercase": return s.uppercased().unicodeScalars.map(\.value)
        case "lowercase": return s.lowercased().unicodeScalars.map(\.value)
        case "capitalize":
            var prev = false, o = ""
            for c in s { let l = c.isLetter || c.isNumber || c == "'" || c == "\u{2019}"; o += l && !prev ? c.uppercased() : String(c); prev = l }
            return o.unicodeScalars.map(\.value)
        default: return s.unicodeScalars.map(\.value)
        }
    }

    // MARK: Counters and generated content

    /// A counter lives in the scope of the parent of the element that made it, so later siblings see it.
    private func enter(_ s: ComputedStyle, at d: Int) {
        if !s.counterReset.isEmpty || !s.counterSet.isEmpty || !s.counterInc.isEmpty || s.display.listItem { touched = true }
        for (n, v) in s.counterReset {
            if let l = counters[n]?.last, l.1 == d { counters[n]![counters[n]!.count - 1].0 = v } else { counters[n, default: []].append((v, d)) }
        }
        for (n, v) in s.counterSet { set(n) { _ in v } }
        var inc = s.counterInc
        if s.display.listItem, !inc.contains(where: { $0.0 == "list-item" }) { inc.append(("list-item", 1)) }
        for (n, v) in inc { set(n) { $0 + v } }
    }
    private func set(_ n: String, _ f: (Int) -> Int) {
        if counters[n, default: []].isEmpty { counters[n] = [(0, 0)] }
        let k = counters[n]!.count - 1
        counters[n]![k].0 = max(-1_000_000_000, min(1_000_000_000, f(counters[n]![k].0)))
    }
    private func leave(_ d: Int) {
        for n in counters.keys { while let l = counters[n]!.last, l.1 > d { counters[n]!.removeLast() } }
    }

    private func pseudo(_ s0: ComputedStyle, _ n: Node, _ which: String, into parent: Box) {
        guard let content = s0.content, s0.display.outer != .none else { return }
        enter(s0, at: depth + 1)
        let s = s0
        let box = Box(s.display.outer == .inline && s.display.inner == .flow || s.display.outer == .contents ? .inline : .block, nil, s)
        box.pseudo = which
        let str = text(content, n, s)
        if !str.isEmpty {
            let t = Box(.text, nil, StyleResolver.anonymous(s, .inline))
            t.text = transformed(str, s.inh.transform)
            box.append(t)
        }
        parent.append(box)
    }
    private func text(_ items: [ContentItem], _ n: Node, _ s: ComputedStyle) -> String {
        var o = ""
        if items.contains(where: { switch $0 { case .text, .attr, .string: return false; default: return true } }) { touched = true }
        for i in items {
            switch i {
            case .text(let t): o += t
            case .attr(let a): o += n.attr(a) ?? ""
            case .counter(let c, let st): o += CounterStyle.format(counters[c]?.last?.0 ?? 0, st)
            case .counters(let c, let sep, let st): o += (counters[c] ?? [(0, 0)]).map { CounterStyle.format($0.0, st) }.joined(separator: sep)
            case .openQuote: o += quote(s, quoteDepth, 0); quoteDepth += 1
            case .closeQuote: quoteDepth = max(0, quoteDepth - 1); o += quote(s, quoteDepth, 1)
            case .noOpenQuote: quoteDepth += 1
            case .noCloseQuote: quoteDepth = max(0, quoteDepth - 1)
            case .string(let k): if k == "\u{1}" { o += n.textContent }
            }
        }
        return o
    }
    private func quote(_ s: ComputedStyle, _ d: Int, _ side: Int) -> String {
        let q = s.inh.quotes
        return q.isEmpty ? "" : q[min(d * 2, q.count - 2) + side]
    }
    private func marker(_ box: Box, _ n: Node, _ s: ComputedStyle, _ ps: ComputedStyle?) {
        if n.name == "li", let v = n.attr("value").flatMap({ Int($0) }) { set("list-item") { _ in v } } else if n.name == "li", let p = n.parent, p.name == "ol", let st = p.attr("start").flatMap({ Int($0) }),
            !p.children.prefix(while: { $0 !== n }).contains(where: { $0.name == "li" }) { set("list-item") { _ in st } }
        var str: String
        if let c = ps?.content { str = text(c, n, s) } else {
            switch s.inh.listType {
            case "none": return
            case "disc": str = "\u{2022} "
            case "circle": str = "\u{25E6} "
            case "square": str = "\u{25AA} "
            case let t where t.hasPrefix("\""): str = String(t.dropFirst())
            default: str = CounterStyle.format(counters["list-item"]?.last?.0 ?? 0, s.inh.listType) + ". "
            }
        }
        var ms = ps ?? StyleResolver.anonymous(s, .inline)
        ms.inh.whiteSpace = .pre
        if s.inh.listInside {
            let b = Box(.inline, nil, ms), t = Box(.text, nil, ms)
            t.text = str.unicodeScalars.map(\.value)
            b.append(t); box.append(b)
        } else { box.markerText = str; box.markerStyle = ms }
    }

    // MARK: Anonymous boxes

    /// Wraps and splits children so that every block holds either blocks or inline content, and tables are complete.
    private func fix(_ b: Box) {
        if b.kind == .text || b.kind == .br || b.kind == .replaced || b.kept { return }
        for c in b.children { fix(c) }
        let d = b.style.display
        if b.kind == .inline { tableParents(b); return }
        switch d.inner {
        case .flex, .grid: wrapItems(b); return
        case .table: tableInside(b); return
        default: break
        }
        if d.isRowGroup { wrapRuns(b, keep: { $0.style.display.outer == .row }, display: Display(outer: .row, inner: .flow)); return }
        if d.outer == .row { wrapRuns(b, keep: { $0.style.display.outer == .cell }, display: Display(outer: .cell, inner: .flowRoot)); return }
        if d.outer == .columnGroup { b.children.removeAll { $0.style.display.outer != .column }; return }
        if d.outer == .column { b.children = []; return }
        tableParents(b)
        blockify(b)
        if b.style.colCount != nil || !b.style.colWidth.isAuto, !b.isColumnSet, d.inner == .flow || d.inner == .flowRoot, b.kind == .block { columnSets(b) }
    }
    private func columnSets(_ b: Box) {
        var out: [Box] = [], run: [Box] = []
        func flush() {
            if run.isEmpty { return }
            let a = Box(.block, nil, StyleResolver.anonymous(b.style, Display(outer: .block, inner: .flowRoot)))
            a.isAnonymous = true; a.isColumnSet = true
            for k in run { a.append(k) }
            out.append(a); run = []
        }
        for c in b.children { if c.style.colSpanAll && isBlockLevel(c) { flush(); out.append(c) } else { run.append(c) } }
        flush()
        b.children = []
        for c in out { b.append(c) }
    }
    private func containsBlock(_ b: Box) -> Bool {
        if b.kind != .inline { return false }
        return b.children.contains { !$0.isInlineLevel && !$0.isOOF && !$0.isFloat || containsBlock($0) }
    }
    private func isBlockLevel(_ c: Box) -> Bool { !c.isInlineLevel && !c.isOOF && !c.isFloat }

    /// Splits an inline with block children into pieces: inline, block, inline and so on.
    private func pieces(_ c: Box) -> [Box] {
        guard containsBlock(c) else { return [c] }
        var out: [Box] = [], cur: Box?
        func open() -> Box {
            if let k = cur { return k }
            let k = Box(.inline, c.node, c.style)
            cur = k
            return k
        }
        _ = open()
        for k in c.children {
            for p in pieces(k) {
                if isBlockLevel(p) {
                    if let q = cur { out.append(q); cur = nil }
                    p.inlineParent = c
                    out.append(p)
                } else { open().append(p) }
            }
        }
        out.append(open())
        let inl = out.filter { $0.node === c.node && $0.kind == .inline }
        for (i, p) in inl.enumerated() { p.contPrev = i > 0; p.contNext = i < inl.count - 1 }
        if let n = c.node { boxes[ObjectIdentifier(n)] = inl[0]; inl[0].continuations = Array(inl.dropFirst()) }
        return out
    }
    private func blockify(_ b: Box) {
        var kids: [Box] = []
        for c in b.children { kids += pieces(c) }
        b.children = []
        guard kids.contains(where: isBlockLevel) else { for k in kids { b.append(k) }; return }
        var run: [Box] = []
        func flush() {
            if run.isEmpty { return }
            // White space and out of flow boxes alone need no anonymous block.
            if !run.contains(where: { $0.isInlineLevel && !$0.isOOF && !$0.isFloat && !blank($0) }) { for k in run where k.kind != .text { b.append(k) } } else {
                let a = Box(.block, nil, StyleResolver.anonymous(b.style, .block))
                a.isAnonymous = true
                for k in run { a.append(k) }
                b.append(a)
            }
            run = []
        }
        for k in kids { if isBlockLevel(k) { flush(); b.append(k) } else { run.append(k) } }
        flush()
    }
    private func blank(_ c: Box) -> Bool {
        c.kind == .text && !c.style.preserves && c.text.allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 || $0 == 12 } && !(c.style.keepsNewlines && c.text.contains(10))
    }
    private func wsText(_ c: Box) -> Bool { c.kind == .text && c.text.allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 || $0 == 12 } }
    private func wrapItems(_ b: Box) {
        tableParents(b)
        var out: [Box] = [], run: [Box] = []
        func flush() {
            if !run.contains(where: { !blank($0) }) { run = []; return }
            let a = Box(.block, nil, StyleResolver.anonymous(b.style, .block))
            a.isAnonymous = true
            for k in run { a.append(k) }
            out.append(a); run = []
        }
        for c in b.children {
            if c.kind == .text || c.kind == .br { run.append(c) } else { flush(); out.append(c) }
        }
        flush()
        b.children = []
        for c in out { b.append(c) }
    }
    private func wrapRuns(_ b: Box, keep: (Box) -> Bool, display: Display) {
        var out: [Box] = [], run: [Box] = []
        func flush() {
            while let l = run.last, wsText(l) { run.removeLast() }
            if run.isEmpty { return }
            let a = Box(.block, nil, StyleResolver.anonymous(b.style, display))
            a.isAnonymous = true
            for k in run { a.append(k) }
            fix(a)
            out.append(a); run = []
        }
        for c in b.children {
            if keep(c) { flush(); out.append(c) } else if c.style.display.outer == .column || c.style.display.outer == .columnGroup { flush() } else if run.isEmpty && (wsText(c) || (c.isOOF)) { if c.isOOF { out.append(c) } } else { run.append(c) }
        }
        flush()
        b.children = []
        for c in out { b.append(c) }
    }
    private func tableInside(_ b: Box) {
        var out: [Box] = [], run: [Box] = []
        func flush() {
            while let l = run.last, wsText(l) { run.removeLast() }
            if run.isEmpty { return }
            let a = Box(.block, nil, StyleResolver.anonymous(b.style, Display(outer: .rowGroup, inner: .flow)))
            a.isAnonymous = true
            for k in run { a.append(k) }
            fix(a)
            out.append(a); run = []
        }
        for c in b.children {
            let o = c.style.display.outer
            if c.kind != .text && (c.style.display.isRowGroup || o == .caption || o == .columnGroup || c.isOOF && run.isEmpty) { flush(); out.append(c) } else if c.kind != .text && o == .column {
                flush()
                if let g = out.last, g.isAnonymous, g.style.display.outer == .columnGroup { g.append(c) } else {
                    let g = Box(.block, nil, StyleResolver.anonymous(b.style, Display(outer: .columnGroup, inner: .flow)))
                    g.isAnonymous = true; g.append(c); out.append(g)
                }
            } else if run.isEmpty && wsText(c) { continue } else { run.append(c) }
        }
        flush()
        b.children = []
        for c in out { b.append(c) }
    }
    /// Wraps stray table parts in anonymous tables.
    private func tableParents(_ b: Box) {
        guard b.children.contains(where: { $0.kind != .text && $0.style.display.isInternalTable && !$0.isOOF && !$0.isFloat }) else { return }
        var out: [Box] = [], run: [Box] = []
        func flush() {
            var tail: [Box] = []
            while let l = run.last, wsText(l) { tail.insert(run.removeLast(), at: 0) }
            if !run.isEmpty {
                let inl = b.kind == .inline || b.children.contains { $0.isInlineLevel && !wsText($0) && !$0.isOOF && !$0.isFloat }
                let a = Box(.block, nil, StyleResolver.anonymous(b.style, Display(outer: inl ? .inline : .block, inner: .table)))
                a.isAnonymous = true
                for k in run { a.append(k) }
                tableInside(a)
                out.append(a)
            }
            out += tail; run = []
        }
        for c in b.children {
            if c.kind != .text && c.style.display.isInternalTable && !c.isOOF { run.append(c) } else if !run.isEmpty && wsText(c) { run.append(c) } else { flush(); out.append(c) }
        }
        flush()
        b.children = []
        for c in out { b.append(c) }
    }
}

enum CounterStyle {
    static func format(_ n: Int, _ s: String) -> String {
        switch s {
        case "none": return ""
        case "disc": return "\u{2022}"
        case "circle": return "\u{25E6}"
        case "square": return "\u{25AA}"
        case "decimal-leading-zero": return n >= 0 && n < 10 ? "0\(n)" : String(n)
        case "lower-alpha", "lower-latin": return alpha(n, 97)
        case "upper-alpha", "upper-latin": return alpha(n, 65)
        case "lower-roman": return roman(n).lowercased()
        case "upper-roman": return roman(n)
        case "lower-greek":
            let g = Array("αβγδεζηθικλμνξοπρστυφχψω")
            var k = n, o = ""
            if n < 1 { return String(n) }
            while k > 0 { k -= 1; o = String(g[k % 24]) + o; k /= 24 }
            return o
        default: return String(n)
        }
    }
    private static func alpha(_ n: Int, _ a: UInt32) -> String {
        if n < 1 { return String(n) }
        var k = n, o = ""
        while k > 0 { k -= 1; o = String(Unicode.Scalar(a + UInt32(k % 26))!) + o; k /= 26 }
        return o
    }
    private static func roman(_ n: Int) -> String {
        if n < 1 || n > 3999 { return String(n) }
        var k = n, o = ""
        for (v, s) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] { while k >= v { o += s; k -= v } }
        return o
    }
}
