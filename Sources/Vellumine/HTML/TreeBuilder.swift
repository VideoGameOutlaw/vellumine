/// The WHATWG tree construction stage.
public final class HTMLParser {
    enum Mode { case initial, beforeHtml, beforeHead, inHead, afterHead, inBody, text, inTable, inTableText, inCaption, inColumnGroup,
        inTableBody, inRow, inCell, inTemplate, afterBody, inFrameset, afterFrameset, afterAfterBody, afterAfterFrameset }
    enum Formatting { case marker, element(Node, [Attr]) }

    let doc = Node(.document)
    var tok: HTMLTokenizer
    var mode = Mode.initial, originalMode = Mode.initial
    var stack: [Node] = []
    var formatting: [Formatting] = []
    var templateModes: [Mode] = []
    var head: Node?, form: Node?
    var framesetOK = true, foster = false, skipLF = false
    var pendingTableText = ""
    var done = false

    init(_ src: String) { tok = HTMLTokenizer(src) }

    /// Parses a complete document. Scripting is treated as disabled for `noscript`.
    public static func parse(_ src: String) -> Node {
        let p = HTMLParser(src)
        while !p.done {
            p.tok.allowCDATA = p.stack.last.map { $0.ns != .html } ?? false
            p.dispatch(p.tok.next())
        }
        return p.doc
    }

    // MARK: Helpers

    static let special: Set<String> = ["address", "applet", "area", "article", "aside", "base", "basefont", "bgsound", "blockquote", "body", "br",
        "button", "caption", "center", "col", "colgroup", "dd", "details", "dir", "div", "dl", "dt", "embed", "fieldset", "figcaption", "figure",
        "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "hr", "html", "iframe", "img",
        "input", "keygen", "li", "link", "listing", "main", "marquee", "menu", "meta", "nav", "noembed", "noframes", "noscript", "object", "ol", "p",
        "param", "plaintext", "pre", "script", "search", "section", "select", "source", "style", "summary", "table", "tbody", "td", "template",
        "textarea", "tfoot", "th", "thead", "title", "tr", "track", "ul", "wbr", "xmp"]
    static let maxDepth = 512
    static let baseScope: Set<String> = ["applet", "caption", "html", "table", "td", "th", "marquee", "object", "select", "template"]
    static let impliedEnd: Set<String> = ["dd", "dt", "li", "optgroup", "option", "p", "rb", "rp", "rt", "rtc"]

    static func isSpecial(_ n: Node) -> Bool {
        switch n.ns {
        case .html: return special.contains(n.name)
        case .mathml: return ["mi", "mo", "mn", "ms", "mtext", "annotation-xml"].contains(n.name)
        case .svg: return ["foreignObject", "desc", "title"].contains(n.name)
        }
    }
    static func scopeMarker(_ n: Node) -> Bool { n.ns == .html ? baseScope.contains(n.name) : isSpecial(n) }

    var cur: Node { stack.last ?? doc }
    func isCur(_ names: String...) -> Bool { cur.ns == .html && cur.isElement && names.contains(cur.name) }

    func inScope(_ extra: Set<String> = [], _ match: (Node) -> Bool) -> Bool {
        for n in stack.reversed() {
            if match(n) { return true }
            if Self.scopeMarker(n) || (n.ns == .html && extra.contains(n.name)) { return false }
        }
        return false
    }
    func hasInScope(_ t: String) -> Bool { inScope { $0.ns == .html && $0.name == t } }
    func hasInButtonScope(_ t: String) -> Bool { inScope(["button"]) { $0.ns == .html && $0.name == t } }
    func hasInListScope(_ t: String) -> Bool { inScope(["ol", "ul"]) { $0.ns == .html && $0.name == t } }
    func hasInTableScope(_ ts: String...) -> Bool {
        for n in stack.reversed() where n.ns == .html {
            if ts.contains(n.name) { return true }
            if n.name == "html" || n.name == "table" || n.name == "template" { return false }
        }
        return false
    }
    func has(_ t: String) -> Bool { stack.contains { $0.ns == .html && $0.name == t } }

    func place(override: Node? = nil) -> (Node, Node?) {
        let target = override ?? cur
        if foster, target.ns == .html, ["table", "tbody", "tfoot", "thead", "tr"].contains(target.name) {
            let ti = stack.lastIndex { $0.ns == .html && $0.name == "template" }
            let tb = stack.lastIndex { $0.ns == .html && $0.name == "table" }
            if let ti, tb == nil || ti > tb! { return (stack[ti].templateContent!, nil) }
            guard let tb else { return (stack[0], nil) }
            if let p = stack[tb].parent { return (p, stack[tb]) }
            return (stack[tb - 1], nil)
        }
        // Like browsers, very deep trees stop growing: further elements become siblings.
        if stack.count > Self.maxDepth, let p = target.parent, p.isElement { return (p, nil) }
        if let c = target.templateContent { return (c, nil) }
        return (target, nil)
    }
    func insertText(_ s: String) {
        if s.isEmpty { return }
        let (p, before) = place()
        if p.kind == .document { return }
        let prev: Node?
        if let before { let i = p.indexOf(before)!; prev = i > 0 ? p.children[i - 1] : nil } else { prev = p.children.last }
        if let prev, prev.kind == .text { prev.name += s; return }
        p.insert(Node(.text, s), before: before)
    }
    func insertComment(_ s: String, in p: Node? = nil) {
        if let p { p.append(Node(.comment, s)) } else { let (q, b) = place(); q.insert(Node(.comment, s), before: b) }
    }
    func make(_ t: String, _ a: [Attr], _ ns: Node.Namespace = .html) -> Node {
        let n = Node(.element, t, ns: ns)
        n.attributes = a
        if t == "template" && ns == .html { n.templateContent = Node(.fragment) }
        return n
    }
    @discardableResult func insert(_ t: String, _ a: [Attr] = [], ns: Node.Namespace = .html) -> Node {
        let n = make(t, a, ns)
        let (p, b) = place()
        p.insert(n, before: b)
        stack.append(n)
        return n
    }
    func popUntil(_ t: String) { popUntil([t]) }
    func popUntil(_ t: Set<String>) { while let n = stack.popLast() { if n.ns == .html && t.contains(n.name) { break } } }
    func implied(except: String = "") {
        while cur.ns == .html, Self.impliedEnd.contains(cur.name), cur.name != except, stack.count > 1 { stack.removeLast() }
    }
    func impliedThorough() {
        while cur.ns == .html, Self.impliedEnd.contains(cur.name) || ["caption", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr"].contains(cur.name),
            stack.count > 1 { stack.removeLast() }
    }
    func closeP() { implied(except: "p"); popUntil("p") }
    func closePIfNeeded() { if hasInButtonScope("p") { closeP() } }
    func clearToMarker() { while let f = formatting.popLast() { if case .marker = f { break } } }
    func fmtIndex(_ n: Node) -> Int? { formatting.lastIndex { if case .element(let e, _) = $0 { return e === n }; return false } }

    func pushFormatting(_ n: Node, _ a: [Attr]) {
        var same: [Int] = []
        for (i, f) in formatting.enumerated().reversed() {
            guard case .element(let e, let ea) = f else { break }
            if e.name == n.name && ea.count == a.count && a.allSatisfy({ x in ea.contains { $0 == x } }) { same.append(i) }
        }
        if same.count >= 3 { formatting.remove(at: same.last!) }
        formatting.append(.element(n, a))
    }
    func reconstruct() {
        guard let last = formatting.last, case .element(let e, _) = last, !stack.contains(where: { $0 === e }) else { return }
        var i = formatting.count - 1
        while i > 0 {
            guard case .element(let p, _) = formatting[i - 1], !stack.contains(where: { $0 === p }) else { break }
            i -= 1
        }
        while i < formatting.count {
            if case .element(let p, let a) = formatting[i] { formatting[i] = .element(insert(p.name, a), a) }
            i += 1
        }
    }

    func adoption(_ t: String) {
        if cur.ns == .html, cur.name == t, fmtIndex(cur) == nil { stack.removeLast(); return }
        for _ in 0..<8 {
            var fi: Int?
            for (i, f) in formatting.enumerated().reversed() {
                guard case .element(let e, _) = f else { break }
                if e.name == t { fi = i; break }
            }
            guard let fi, case .element(let fe, let fa) = formatting[fi] else { anyOtherEnd(t); return }
            guard let si = stack.lastIndex(where: { $0 === fe }) else { formatting.remove(at: fi); return }
            if !inScope([], { $0 === fe }) { return }
            guard let bi = stack[(si + 1)...].firstIndex(where: Self.isSpecial) else {
                stack.removeSubrange(si...); formatting.remove(at: fi); return
            }
            let furthest = stack[bi], ancestor = stack[si - 1]
            var bookmark = fi, nodeIdx = bi, last = furthest, inner = 0
            while true {
                inner += 1; nodeIdx -= 1
                let node = stack[nodeIdx]
                if node === fe { break }
                var nf = fmtIndex(node)
                if inner > 3, let k = nf { formatting.remove(at: k); if k < bookmark { bookmark -= 1 }; nf = nil }
                guard let k = nf, case .element(_, let na) = formatting[k] else { stack.remove(at: nodeIdx); continue }
                let clone = make(node.name, na)
                formatting[k] = .element(clone, na)
                stack[nodeIdx] = clone
                if last === furthest { bookmark = k + 1 }
                clone.append(last)
                last = clone
            }
            last.detach()
            let (p, b) = place(override: ancestor)
            p.insert(last, before: b)
            let clone = make(fe.name, fa)
            for c in furthest.children { clone.append(c) }
            furthest.append(clone)
            if let k = fmtIndex(fe) { formatting.remove(at: k); if k < bookmark { bookmark -= 1 } }
            formatting.insert(.element(clone, fa), at: min(bookmark, formatting.count))
            stack.removeAll { $0 === fe }
            let f2 = stack.lastIndex { $0 === furthest }!
            stack.insert(clone, at: f2 + 1)
        }
    }
    func anyOtherEnd(_ t: String) {
        var i = stack.count - 1
        while i > 0 {
            let n = stack[i]
            if n.ns == .html && n.name == t { implied(except: t); if i < stack.count { stack.removeSubrange(i...) }; return }
            if Self.isSpecial(n) { return }
            i -= 1
        }
    }

    func resetMode() {
        for (i, n) in stack.enumerated().reversed() {
            let last = i == 0
            if n.ns != .html { if last { mode = .inBody; return }; continue }
            switch n.name {
            case "td", "th": if !last { mode = .inCell; return }
            case "tr": mode = .inRow; return
            case "tbody", "thead", "tfoot": mode = .inTableBody; return
            case "caption": mode = .inCaption; return
            case "colgroup": mode = .inColumnGroup; return
            case "table": mode = .inTable; return
            case "template": mode = templateModes.last ?? .inBody; return
            case "head": if !last { mode = .inHead; return }
            case "body": mode = .inBody; return
            case "frameset": mode = .inFrameset; return
            case "html": mode = head == nil ? .beforeHead : .afterHead; return
            default: break
            }
            if last { mode = .inBody; return }
        }
    }

    // MARK: Dispatch

    func dispatch(_ t: HTMLToken) {
        var t = t
        if skipLF {
            skipLF = false
            if case .chars(var s) = t, s.unicodeScalars.first == "\n" {
                s.unicodeScalars.removeFirst()
                if s.isEmpty { return }
                t = .chars(s)
            }
        }
        guard let n = stack.last, n.ns != .html else { html(t); return }
        let mathText = n.ns == .mathml && ["mi", "mo", "mn", "ms", "mtext"].contains(n.name)
        let htmlPoint = (n.ns == .svg && ["foreignObject", "desc", "title"].contains(n.name))
            || (n.ns == .mathml && n.name == "annotation-xml" && ["text/html", "application/xhtml+xml"].contains((n.attr("encoding") ?? "").lowercased()))
        switch t {
        case .eof: html(t)
        case .chars where mathText || htmlPoint: html(t)
        case .start(let s, _, _) where htmlPoint || (mathText && s != "mglyph" && s != "malignmark")
            || (n.ns == .mathml && n.name == "annotation-xml" && s == "svg"): html(t)
        default: foreign(t)
        }
    }

    static let breakout: Set<String> = ["b", "big", "blockquote", "body", "br", "center", "code", "dd", "div", "dl", "dt", "em", "embed", "h1", "h2",
        "h3", "h4", "h5", "h6", "head", "hr", "i", "img", "li", "listing", "menu", "meta", "nobr", "ol", "p", "pre", "ruby", "s", "small", "span",
        "strong", "strike", "sub", "sup", "table", "tt", "u", "ul", "var"]
    static let svgTags: [String: String] = {
        var m: [String: String] = [:]
        for t in ["altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform", "clipPath", "feBlend", "feColorMatrix",
            "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feDropShadow", "feFlood",
            "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology", "feOffset", "fePointLight",
            "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence", "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath"] { m[t.lowercased()] = t }
        return m
    }()
    static let svgAttrs: [String: String] = {
        var m: [String: String] = [:]
        for t in ["attributeName", "attributeType", "baseFrequency", "baseProfile", "calcMode", "clipPathUnits", "diffuseConstant", "edgeMode",
            "filterUnits", "glyphRef", "gradientTransform", "gradientUnits", "kernelMatrix", "kernelUnitLength", "keyPoints", "keySplines", "keyTimes",
            "lengthAdjust", "limitingConeAngle", "markerHeight", "markerUnits", "markerWidth", "maskContentUnits", "maskUnits", "numOctaves", "pathLength",
            "patternContentUnits", "patternTransform", "patternUnits", "pointsAtX", "pointsAtY", "pointsAtZ", "preserveAlpha", "preserveAspectRatio",
            "primitiveUnits", "refX", "refY", "repeatCount", "repeatDur", "requiredExtensions", "requiredFeatures", "specularConstant",
            "specularExponent", "spreadMethod", "startOffset", "stdDeviation", "stitchTiles", "surfaceScale", "systemLanguage", "tableValues", "targetX",
            "targetY", "textLength", "viewBox", "viewTarget", "xChannelSelector", "yChannelSelector", "zoomAndPan"] { m[t.lowercased()] = t }
        return m
    }()
    func adjust(_ a: [Attr], _ ns: Node.Namespace) -> [Attr] {
        a.map { x in
            if ns == .svg, let n = Self.svgAttrs[x.name] { return (n, x.value) }
            if ns == .mathml, x.name == "definitionurl" { return ("definitionURL", x.value) }
            return x
        }
    }

    func foreign(_ t: HTMLToken) {
        switch t {
        case .chars(let s):
            insertText(String(String.UnicodeScalarView(s.unicodeScalars.map { $0.value == 0 ? "\u{FFFD}" : $0 })))
            if s.unicodeScalars.contains(where: { !HTMLTokenizer.ws($0.value) && $0.value != 0 }) { framesetOK = false }
        case .comment(let s): insertComment(s)
        case .doctype: break
        case .start(let n, let a, let sc):
            if Self.breakout.contains(n) || (n == "font" && a.contains { ["color", "face", "size"].contains($0.name) }) {
                popForeign(); html(t); return
            }
            let ns = cur.ns
            insert(ns == .svg ? Self.svgTags[n] ?? n : n, adjust(a, ns), ns: ns)
            if sc { stack.removeLast() }
        case .end(let n):
            if n == "br" || n == "p" { popForeign(); html(t); return }
            var i = stack.count - 1
            while i > 0 {
                if stack[i].name.lowercased() == n { stack.removeSubrange(i...); return }
                i -= 1
                if stack[i].ns == .html { html(t); return }
            }
        case .eof: break
        }
    }
    func popForeign() {
        while let n = stack.last, n.ns != .html,
            !(n.ns == .mathml && ["mi", "mo", "mn", "ms", "mtext"].contains(n.name)),
            !(n.ns == .svg && ["foreignObject", "desc", "title"].contains(n.name)),
            !(n.ns == .mathml && n.name == "annotation-xml" && ["text/html", "application/xhtml+xml"].contains((n.attr("encoding") ?? "").lowercased())) {
            stack.removeLast()
        }
    }

    func html(_ t: HTMLToken) { process(t, mode) }

    func process(_ t: HTMLToken, _ m: Mode) {
        switch m {
        case .initial: initial(t)
        case .beforeHtml: beforeHtml(t)
        case .beforeHead: beforeHead(t)
        case .inHead: inHead(t)
        case .afterHead: afterHead(t)
        case .inBody: inBody(t)
        case .text: textMode(t)
        case .inTable: inTable(t)
        case .inTableText: inTableText(t)
        case .inCaption: inCaption(t)
        case .inColumnGroup: inColumnGroup(t)
        case .inTableBody: inTableBody(t)
        case .inRow: inRow(t)
        case .inCell: inCell(t)
        case .inTemplate: inTemplate(t)
        case .afterBody: afterBody(t)
        case .inFrameset: inFrameset(t)
        case .afterFrameset: afterFrameset(t)
        case .afterAfterBody: afterAfterBody(t)
        case .afterAfterFrameset: afterAfterFrameset(t)
        }
    }
    func stop() { done = true }

    /// Splits leading white space from a character token.
    func splitWS(_ s: String) -> (String, String) {
        let u = s.unicodeScalars
        let i = u.firstIndex { !HTMLTokenizer.ws($0.value) } ?? u.endIndex
        return (String(u[..<i]), String(u[i...]))
    }
    func wsOnly(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { HTMLTokenizer.ws($0.value) })) }
}
