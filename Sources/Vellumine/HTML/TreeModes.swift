extension HTMLParser {
    func rawtext(_ n: String, _ a: [Attr], _ m: HTMLTokenizer.Mode) {
        insert(n, a); tok.mode = m; originalMode = mode; mode = .text
    }
    func mergeAttrs(_ a: [Attr], _ n: Node) {
        for x in a where n.attr(x.name) == nil { n.attributes.append(x) }
    }

    func initial(_ t: HTMLToken) {
        switch t {
        case .chars(let s):
            let (_, rest) = splitWS(s)
            if rest.isEmpty { return }
            doc.quirks = true; mode = .beforeHtml; process(.chars(rest), mode)
        case .comment(let s): insertComment(s, in: doc)
        case .doctype(let n, let p, let s, let q):
            let d = Node(.doctype, n)
            d.publicID = p ?? ""; d.systemID = s ?? ""
            doc.append(d)
            let pl = (p ?? "").lowercased()
            if q || n != "html" || pl.hasPrefix("-//w3c//dtd html 3") || pl.hasPrefix("-//ietf//dtd html") || pl == "html"
                || pl.hasPrefix("-//w3c//dtd html 4.0 transitional") || (s == nil && pl.hasPrefix("-//w3c//dtd html 4.01 transitional")) { doc.quirks = true }
            mode = .beforeHtml
        default: doc.quirks = true; mode = .beforeHtml; process(t, mode)
        }
    }
    func beforeHtml(_ t: HTMLToken) {
        func make0() { let n = make("html", []); doc.append(n); stack.append(n); mode = .beforeHead }
        switch t {
        case .doctype: return
        case .comment(let s): insertComment(s, in: doc)
        case .chars(let s):
            let (_, rest) = splitWS(s)
            if rest.isEmpty { return }
            make0(); process(.chars(rest), mode)
        case .start("html", let a, _):
            let n = make("html", a); doc.append(n); stack.append(n); mode = .beforeHead
        case .end(let n) where !["head", "body", "html", "br"].contains(n): return
        default: make0(); process(t, mode)
        }
    }
    func beforeHead(_ t: HTMLToken) {
        func make0() { head = insert("head"); mode = .inHead }
        switch t {
        case .chars(let s):
            let (_, rest) = splitWS(s)
            if rest.isEmpty { return }
            make0(); process(.chars(rest), mode)
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .start("html", _, _): inBody(t)
        case .start("head", let a, _): head = insert("head", a); mode = .inHead
        case .end(let n) where !["head", "body", "html", "br"].contains(n): return
        default: make0(); process(t, mode)
        }
    }
    func inHead(_ t: HTMLToken) {
        switch t {
        case .chars(let s):
            let (w, rest) = splitWS(s)
            insertText(w)
            if rest.isEmpty { return }
            stack.removeLast(); mode = .afterHead; process(.chars(rest), mode)
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .start(let n, let a, _):
            switch n {
            case "html": inBody(t)
            case "base", "basefont", "bgsound", "link", "meta": insert(n, a); stack.removeLast()
            case "title": rawtext(n, a, .rcdata)
            case "noframes", "style": rawtext(n, a, .rawtext)
            case "noscript":
                // Scripting is disabled here, so the content is parsed as markup.
                insert(n, a)
            case "script": rawtext(n, a, .script)
            case "template":
                insert(n, a); formatting.append(.marker); framesetOK = false
                mode = .inTemplate; templateModes.append(.inTemplate)
            case "head": return
            default: leaveHead(t)
            }
        case .end(let n):
            switch n {
            case "head": stack.removeLast(); mode = .afterHead
            case "noscript": if isCur("noscript") { stack.removeLast() }
            case "template":
                guard has("template") else { return }
                impliedThorough(); popUntil("template"); clearToMarker()
                templateModes.removeLast(); resetMode()
            case "body", "html", "br": leaveHead(t)
            default: return
            }
        case .eof: leaveHead(t)
        }
    }
    private func leaveHead(_ t: HTMLToken) {
        if isCur("noscript") { stack.removeLast() }
        stack.removeLast(); mode = .afterHead; process(t, mode)
    }
    func afterHead(_ t: HTMLToken) {
        func make0() { insert("body"); mode = .inBody }
        switch t {
        case .chars(let s):
            let (w, rest) = splitWS(s)
            insertText(w)
            if rest.isEmpty { return }
            make0(); process(.chars(rest), mode)
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .start("html", _, _): inBody(t)
        case .start("body", let a, _): insert("body", a); framesetOK = false; mode = .inBody
        case .start("frameset", let a, _): insert("frameset", a); mode = .inFrameset
        case .start(let n, _, _) where ["base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "template", "title"].contains(n):
            guard let h = head else { return }
            stack.append(h); inHead(t)
            stack.removeAll { $0 === h }
        case .start("head", _, _): return
        case .end("template"): inHead(t)
        case .end(let n) where !["body", "html", "br"].contains(n): return
        default: make0(); process(t, mode)
        }
    }

    func textMode(_ t: HTMLToken) {
        switch t {
        case .chars(let s): insertText(s)
        case .eof: stack.removeLast(); mode = originalMode; process(t, mode)
        case .end: stack.removeLast(); mode = originalMode
        default: break
        }
    }

    func inBody(_ t: HTMLToken) {
        switch t {
        case .chars(let raw):
            let s = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value != 0 }))
            if s.isEmpty { return }
            reconstruct(); insertText(s)
            if s.unicodeScalars.contains(where: { !HTMLTokenizer.ws($0.value) }) { framesetOK = false }
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .eof: if templateModes.isEmpty { stop() } else { inTemplate(t) }
        case .start(let n, let a, let sc): bodyStart(t, n, a, sc)
        case .end(let n): bodyEnd(t, n)
        }
    }

    private func bodyStart(_ t: HTMLToken, _ n: String, _ a: [Attr], _ sc: Bool) {
        switch n {
        case "html": if !has("template") { mergeAttrs(a, stack[0]) }
        case "base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "template", "title": inHead(t)
        case "body":
            guard stack.count > 1, stack[1].name == "body", !has("template") else { return }
            framesetOK = false; mergeAttrs(a, stack[1])
        case "frameset":
            guard stack.count > 1, stack[1].name == "body", framesetOK else { return }
            stack[1].detach(); stack.removeSubrange(1...)
            insert(n, a); mode = .inFrameset
        case "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset", "figcaption", "figure", "footer",
            "header", "hgroup", "main", "menu", "nav", "ol", "p", "search", "section", "summary", "ul":
            closePIfNeeded(); insert(n, a)
        case "h1", "h2", "h3", "h4", "h5", "h6":
            closePIfNeeded()
            if isCur("h1", "h2", "h3", "h4", "h5", "h6") { stack.removeLast() }
            insert(n, a)
        case "pre", "listing": closePIfNeeded(); insert(n, a); skipLF = true; framesetOK = false
        case "form":
            if form != nil && !has("template") { return }
            closePIfNeeded()
            let f = insert(n, a)
            if !has("template") { form = f }
        case "li":
            framesetOK = false
            for node in stack.reversed() {
                if node.ns == .html && node.name == "li" { implied(except: "li"); popUntil("li"); break }
                if Self.isSpecial(node) && !(node.ns == .html && ["address", "div", "p"].contains(node.name)) { break }
            }
            closePIfNeeded(); insert(n, a)
        case "dd", "dt":
            framesetOK = false
            for node in stack.reversed() {
                if node.ns == .html && (node.name == "dd" || node.name == "dt") { implied(except: node.name); popUntil(node.name); break }
                if Self.isSpecial(node) && !(node.ns == .html && ["address", "div", "p"].contains(node.name)) { break }
            }
            closePIfNeeded(); insert(n, a)
        case "plaintext": closePIfNeeded(); insert(n, a); tok.mode = .plaintext
        case "button":
            if hasInScope("button") { implied(); popUntil("button") }
            reconstruct(); insert(n, a); framesetOK = false
        case "a":
            for f in formatting.reversed() {
                guard case .element(let e, _) = f else { break }
                if e.name == "a" {
                    adoption("a")
                    if let k = fmtIndex(e) { formatting.remove(at: k) }
                    stack.removeAll { $0 === e }
                    break
                }
            }
            reconstruct(); pushFormatting(insert(n, a), a)
        case "b", "big", "code", "em", "font", "i", "s", "small", "strike", "strong", "tt", "u":
            reconstruct(); pushFormatting(insert(n, a), a)
        case "nobr":
            reconstruct()
            if hasInScope("nobr") { adoption("nobr"); reconstruct() }
            pushFormatting(insert(n, a), a)
        case "applet", "marquee", "object": reconstruct(); insert(n, a); formatting.append(.marker); framesetOK = false
        case "table":
            if !doc.quirks { closePIfNeeded() }
            insert(n, a); framesetOK = false; mode = .inTable
        case "area", "br", "embed", "img", "keygen", "wbr":
            reconstruct(); insert(n, a); stack.removeLast(); framesetOK = false
        case "input":
            if hasInScope("select") { popUntil("select") }
            reconstruct(); insert(n, a); stack.removeLast()
            if a.first(where: { $0.name == "type" })?.value.lowercased() != "hidden" { framesetOK = false }
        case "param", "source", "track": insert(n, a); stack.removeLast()
        case "hr":
            closePIfNeeded()
            if hasInScope("select") { implied() }
            insert(n, a); stack.removeLast(); framesetOK = false
        case "image": bodyStart(.start("img", a, selfClosing: sc), "img", a, sc)
        case "textarea": insert(n, a); skipLF = true; tok.mode = .rcdata; originalMode = mode; framesetOK = false; mode = .text
        case "xmp": closePIfNeeded(); reconstruct(); framesetOK = false; rawtext(n, a, .rawtext)
        case "iframe": framesetOK = false; rawtext(n, a, .rawtext)
        case "noembed": rawtext(n, a, .rawtext)
        case "select":
            if hasInScope("select") { popUntil("select"); return }
            reconstruct(); insert(n, a); framesetOK = false
        case "option":
            if hasInScope("select") { implied(except: "optgroup") } else if isCur("option") { stack.removeLast() }
            reconstruct(); insert(n, a)
        case "optgroup":
            if hasInScope("select") { implied() } else if isCur("option") { stack.removeLast() }
            reconstruct(); insert(n, a)
        case "rb", "rtc": if hasInScope("ruby") { implied() }; insert(n, a)
        case "rp", "rt": if hasInScope("ruby") { implied(except: "rtc") }; insert(n, a)
        case "math", "svg":
            reconstruct()
            let ns: Node.Namespace = n == "svg" ? .svg : .mathml
            insert(n, adjust(a, ns), ns: ns)
            if sc { stack.removeLast() }
        case "caption", "col", "colgroup", "frame", "head", "tbody", "td", "tfoot", "th", "thead", "tr": return
        default: reconstruct(); insert(n, a)
        }
    }

    private func bodyEnd(_ t: HTMLToken, _ n: String) {
        switch n {
        case "template": inHead(t)
        case "body": if hasInScope("body") { mode = .afterBody }
        case "html": if hasInScope("body") { mode = .afterBody; process(t, mode) }
        case "address", "article", "aside", "blockquote", "button", "center", "details", "dialog", "dir", "div", "dl", "fieldset", "figcaption", "figure",
            "footer", "header", "hgroup", "listing", "main", "menu", "nav", "ol", "pre", "search", "section", "select", "summary", "ul":
            guard hasInScope(n) else { return }
            implied(); popUntil(n)
        case "form":
            if !has("template") {
                let node = form; form = nil
                guard let node, inScope([], { $0 === node }) else { return }
                implied(); stack.removeAll { $0 === node }
            } else {
                guard hasInScope("form") else { return }
                implied(); popUntil("form")
            }
        case "p":
            if !hasInButtonScope("p") { insert("p") }
            closeP()
        case "li": if hasInListScope("li") { implied(except: "li"); popUntil("li") }
        case "dd", "dt": if hasInScope(n) { implied(except: n); popUntil(n) }
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let hs: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
            guard inScope([], { $0.ns == .html && hs.contains($0.name) }) else { return }
            implied(); popUntil(hs)
        case "a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u": adoption(n)
        case "applet", "marquee", "object":
            guard hasInScope(n) else { return }
            implied(); popUntil(n); clearToMarker()
        case "br": bodyStart(.start("br", [], selfClosing: false), "br", [], false)
        default: anyOtherEnd(n)
        }
    }

    // MARK: Tables

    private func clearStack(_ names: Set<String>) {
        while !(cur.ns == .html && (names.contains(cur.name) || cur.name == "template" || cur.name == "html")) && stack.count > 1 { stack.removeLast() }
    }
    func inTable(_ t: HTMLToken) {
        switch t {
        case .chars where isCur("table", "tbody", "template", "tfoot", "thead", "tr"):
            pendingTableText = ""; originalMode = mode; mode = .inTableText; process(t, mode)
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .start(let n, let a, _):
            switch n {
            case "caption": clearStack(["table"]); formatting.append(.marker); insert(n, a); mode = .inCaption
            case "colgroup": clearStack(["table"]); insert(n, a); mode = .inColumnGroup
            case "col": clearStack(["table"]); insert("colgroup"); mode = .inColumnGroup; process(t, mode)
            case "tbody", "tfoot", "thead": clearStack(["table"]); insert(n, a); mode = .inTableBody
            case "td", "th", "tr": clearStack(["table"]); insert("tbody"); mode = .inTableBody; process(t, mode)
            case "table":
                guard hasInTableScope("table") else { return }
                popUntil("table"); resetMode(); process(t, mode)
            case "style", "script", "template": inHead(t)
            case "input" where a.first(where: { $0.name == "type" })?.value.lowercased() == "hidden":
                insert(n, a); stack.removeLast()
            case "form":
                if form != nil || has("template") { return }
                form = insert(n, a); stack.removeLast()
            default: fosterBody(t)
            }
        case .end(let n):
            switch n {
            case "table":
                guard hasInTableScope("table") else { return }
                popUntil("table"); resetMode()
            case "body", "caption", "col", "colgroup", "html", "tbody", "td", "tfoot", "th", "thead", "tr": return
            case "template": inHead(t)
            default: fosterBody(t)
            }
        case .eof: inBody(t)
        default: fosterBody(t)
        }
    }
    private func fosterBody(_ t: HTMLToken) { foster = true; inBody(t); foster = false }
    func inTableText(_ t: HTMLToken) {
        if case .chars(let s) = t {
            pendingTableText += String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value != 0 }))
            return
        }
        let s = pendingTableText
        if s.unicodeScalars.contains(where: { !HTMLTokenizer.ws($0.value) }) { fosterBody(.chars(s)) } else { insertText(s) }
        mode = originalMode
        process(t, mode)
    }
    func inCaption(_ t: HTMLToken) {
        func close() -> Bool {
            guard hasInTableScope("caption") else { return false }
            implied(); popUntil("caption"); clearToMarker(); mode = .inTable
            return true
        }
        switch t {
        case .end("caption"): _ = close()
        case .start(let n, _, _) where ["caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr"].contains(n):
            if close() { process(t, mode) }
        case .end("table"): if close() { process(t, mode) }
        case .end(let n) where ["body", "col", "colgroup", "html", "tbody", "td", "tfoot", "th", "thead", "tr"].contains(n): return
        default: inBody(t)
        }
    }
    func inColumnGroup(_ t: HTMLToken) {
        switch t {
        case .chars(let s):
            let (w, rest) = splitWS(s)
            insertText(w)
            if !rest.isEmpty { other(.chars(rest)) }
        case .comment(let s): insertComment(s)
        case .doctype: return
        case .start("html", _, _): inBody(t)
        case .start("col", let a, _): insert("col", a); stack.removeLast()
        case .end("colgroup"): if isCur("colgroup") { stack.removeLast(); mode = .inTable }
        case .end("col"): return
        case .start("template", _, _), .end("template"): inHead(t)
        case .eof: inBody(t)
        default: other(t)
        }
        func other(_ t: HTMLToken) {
            guard isCur("colgroup") else { return }
            stack.removeLast(); mode = .inTable; process(t, mode)
        }
    }
    func inTableBody(_ t: HTMLToken) {
        let ctx: Set<String> = ["tbody", "tfoot", "thead"]
        switch t {
        case .start("tr", let a, _): clearStack(ctx); insert("tr", a); mode = .inRow
        case .start("th", _, _), .start("td", _, _): clearStack(ctx); insert("tr"); mode = .inRow; process(t, mode)
        case .end(let n) where ctx.contains(n):
            guard hasInTableScope(n) else { return }
            clearStack(ctx); stack.removeLast(); mode = .inTable
        case .start(let n, _, _) where ["caption", "col", "colgroup", "tbody", "tfoot", "thead"].contains(n): leave()
        case .end("table"): leave()
        case .end(let n) where ["body", "caption", "col", "colgroup", "html", "td", "th", "tr"].contains(n): return
        default: inTable(t)
        }
        func leave() {
            guard hasInTableScope("tbody", "thead", "tfoot") else { return }
            clearStack(ctx); stack.removeLast(); mode = .inTable; process(t, mode)
        }
    }
    func inRow(_ t: HTMLToken) {
        func close() -> Bool {
            guard hasInTableScope("tr") else { return false }
            clearStack(["tr"]); stack.removeLast(); mode = .inTableBody
            return true
        }
        switch t {
        case .start(let n, let a, _) where n == "th" || n == "td":
            clearStack(["tr"]); insert(n, a); mode = .inCell; formatting.append(.marker)
        case .end("tr"): _ = close()
        case .start(let n, _, _) where ["caption", "col", "colgroup", "tbody", "tfoot", "thead", "tr"].contains(n): if close() { process(t, mode) }
        case .end("table"): if close() { process(t, mode) }
        case .end(let n) where ["tbody", "tfoot", "thead"].contains(n):
            guard hasInTableScope(n) else { return }
            if close() { process(t, mode) }
        case .end(let n) where ["body", "caption", "col", "colgroup", "html", "td", "th"].contains(n): return
        default: inTable(t)
        }
    }
    func inCell(_ t: HTMLToken) {
        func close() { implied(); popUntil(["td", "th"]); clearToMarker(); mode = .inRow }
        switch t {
        case .end(let n) where n == "td" || n == "th":
            guard hasInTableScope(n) else { return }
            implied(); popUntil(n); clearToMarker(); mode = .inRow
        case .start(let n, _, _) where ["caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr"].contains(n):
            guard hasInTableScope("td", "th") else { return }
            close(); process(t, mode)
        case .end(let n) where ["body", "caption", "col", "colgroup", "html"].contains(n): return
        case .end(let n) where ["table", "tbody", "tfoot", "thead", "tr"].contains(n):
            guard hasInTableScope(n) else { return }
            close(); process(t, mode)
        default: inBody(t)
        }
    }

    // MARK: Templates, frames and the end

    func inTemplate(_ t: HTMLToken) {
        func swap(_ m: Mode) { templateModes.removeLast(); templateModes.append(m); mode = m; process(t, m) }
        switch t {
        case .chars, .comment, .doctype: inBody(t)
        case .start(let n, _, _):
            switch n {
            case "base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "template", "title": inHead(t)
            case "caption", "colgroup", "tbody", "tfoot", "thead": swap(.inTable)
            case "col": swap(.inColumnGroup)
            case "tr": swap(.inTableBody)
            case "td", "th": swap(.inRow)
            default: swap(.inBody)
            }
        case .end("template"): inHead(t)
        case .end: return
        case .eof:
            guard has("template") else { stop(); return }
            popUntil("template"); clearToMarker(); templateModes.removeLast(); resetMode(); process(t, mode)
        }
    }
    func afterBody(_ t: HTMLToken) {
        switch t {
        case .chars(let s):
            let (w, rest) = splitWS(s)
            if !w.isEmpty { inBody(.chars(w)) }
            if !rest.isEmpty { mode = .inBody; process(.chars(rest), mode) }
        case .comment(let s): insertComment(s, in: stack[0])
        case .doctype: return
        case .start("html", _, _): inBody(t)
        case .end("html"): mode = .afterAfterBody
        case .eof: stop()
        default: mode = .inBody; process(t, mode)
        }
    }
    func inFrameset(_ t: HTMLToken) {
        switch t {
        case .chars(let s): insertText(wsOnly(s))
        case .comment(let s): insertComment(s)
        case .start("html", _, _): inBody(t)
        case .start("frameset", let a, _): insert("frameset", a)
        case .end("frameset"):
            if stack.count > 1 { stack.removeLast(); if !isCur("frameset") { mode = .afterFrameset } }
        case .start("frame", let a, _): insert("frame", a); stack.removeLast()
        case .start("noframes", _, _): inHead(t)
        case .eof: stop()
        default: return
        }
    }
    func afterFrameset(_ t: HTMLToken) {
        switch t {
        case .chars(let s): insertText(wsOnly(s))
        case .comment(let s): insertComment(s)
        case .start("html", _, _): inBody(t)
        case .end("html"): mode = .afterAfterFrameset
        case .start("noframes", _, _): inHead(t)
        case .eof: stop()
        default: return
        }
    }
    func afterAfterBody(_ t: HTMLToken) {
        switch t {
        case .comment(let s): insertComment(s, in: doc)
        case .doctype: return
        case .chars(let s) where splitWS(s).1.isEmpty: inBody(t)
        case .start("html", _, _): inBody(t)
        case .eof: stop()
        default: mode = .inBody; process(t, mode)
        }
    }
    func afterAfterFrameset(_ t: HTMLToken) {
        switch t {
        case .comment(let s): insertComment(s, in: doc)
        case .chars(let s) where splitWS(s).1.isEmpty: inBody(t)
        case .chars(let s): let w = wsOnly(s); if !w.isEmpty { inBody(.chars(w)) }
        case .start("html", _, _): inBody(t)
        case .start("noframes", _, _): inHead(t)
        case .eof: stop()
        default: return
        }
    }
}
