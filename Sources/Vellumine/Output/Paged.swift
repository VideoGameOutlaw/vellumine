/// A document cut into pages, with page margin boxes, running headers and footnotes.
public final class PagedDocument {
    public let document: Document
    public let pageWidth: Double, pageHeight: Double
    let margins: (t: Double, r: Double, b: Double, l: Double)
    private let rules: [PageRule]
    private let flowW: Double, flowH: Double
    public private(set) var pageCount = 1
    private var notes: [Int: [Box]] = [:]
    private static let noteGap = 14.0

    public init(html: String, fonts: FontSet, images: @escaping (String) -> Bitmap? = { _ in nil }) {
        // Page rules come first, because they set the size that everything else is laid out in.
        var s = StyleSheet()
        HTMLParser.parse(html).walk { n in if n.isElement, n.name == "style" { s.add(n.textContent) } }
        rules = s.pages
        var w = 793.7, h = 1122.5, m = (t: 75.6, r: 75.6, b: 75.6, l: 75.6)
        let vp = VP(c: ValueContext())
        for r in rules where r.selector.isEmpty {
            for d in r.declarations {
                if d.name == "size" { (w, h) = Self.size(words(d.value), vp) ?? (w, h); continue }
                for (n, v) in Shorthand.expand(d.name, d.value) ?? [] {
                    guard v.count == 1, let x = vp.px(v[0]) else { continue }
                    switch n { case "margin-top": m.t = x; case "margin-right": m.r = x; case "margin-bottom": m.b = x; case "margin-left": m.l = x; default: break }
                }
            }
        }
        pageWidth = w; pageHeight = h; margins = m
        flowW = max(20, w - m.l - m.r); flowH = max(20, h - m.t - m.b)
        document = Document(html: html, viewport: Viewport(width: flowW, height: flowH, print: true), fonts: fonts, images: images)
    }
    private static func size(_ a: [CV], _ vp: VP) -> (Double, Double)? {
        let names: [String: (Double, Double)] = ["a3": (297, 420), "a4": (210, 297), "a5": (148, 210), "a6": (105, 148), "b5": (176, 250), "letter": (215.9, 279.4), "legal": (215.9, 355.6)]
        var r: (Double, Double)?, l: [Double] = [], landscape = false
        for v in a {
            if case .ident(let i) = v { if let n = names[i.asciiLower] { r = (n.0 * 96 / 25.4, n.1 * 96 / 25.4) } else if i.asciiLower == "landscape" { landscape = true } } else if let x = vp.px(v, neg: false) { l.append(x) }
        }
        if l.count == 1 { r = (l[0], l[0]) } else if l.count == 2 { r = (l[0], l[1]) }
        if let q = r, landscape { r = (q.1, q.0) }
        return r
    }

    public func layout() {
        var reserved: [Int: Double] = [:]
        for _ in 0..<5 {
            var f = FlowInfo(height: flowH, width: flowW, gap: 0, count: 1, top: 0, left: 0, isPage: true)
            f.reserved = reserved
            document.pageFlow = f
            document.layout()
            let next = placeNotes()
            if next == reserved { break }
            reserved = next
        }
        pageCount = max(1, Int((document.contentSize.height / flowH - 0.001).rounded(.up)))
    }
    private func page(_ y: Double) -> Int { max(0, Int((y / flowH + 0.0001).rounded(.down))) }
    /// Lays out footnotes below the page of their call, and returns the space they need per page.
    private func placeNotes() -> [Int: Double] {
        notes = [:]
        guard !document.footnotes.isEmpty, let root = document.boxRoot, let l = document.layouter else { return [:] }
        var pages: [Int: Int] = [:]
        root.walk { b in
            if let t = b.markerText, t.hasPrefix("footnote"), let k = Int(t.dropFirst(8)), let r = l.rects(b).first { pages[k - 1] = page(r.y) }
        }
        var need: [Int: Double] = [:]
        for (i, n) in document.footnotes.enumerated() {
            l.layout(n, Space(cbW: flowW, cbH: nil))
            let p = pages[i] ?? 0
            notes[p, default: []].append(n)
            need[p] = (need[p] ?? Self.noteGap) + n.h + n.mT + n.mB
        }
        for (p, list) in notes {
            var y = Double(p + 1) * flowH - need[p]! + Self.noteGap
            for n in list { l.placeAt(n, n.mL, y + n.mT); y += n.h + n.mT + n.mB }
        }
        return need
    }

    // MARK: Margin boxes

    private func matches(_ r: PageRule, _ p: Int) -> Bool {
        switch r.selector { case "": return true; case ":first": return p == 0; case ":left": return p % 2 == 1; case ":right": return p % 2 == 0; default: return false }
    }
    private func strings() -> [(page: Int, name: String, value: String)] {
        var out: [(Int, String, String)] = []
        document.boxRoot?.walk { b in
            guard let n = b.node, b.kind != .text, !b.style.stringSet.isEmpty, let r = document.layouter.rects(b).first else { return }
            for (name, items) in b.style.stringSet {
                var v = ""
                for i in items { switch i { case .text(let t): v += t; case .attr(let a): v += n.attr(a) ?? ""; case .string("\u{1}"): v += n.textContent; default: break } }
                out.append((page(r.y), name, v))
            }
        }
        return out.map { (page: $0.0, name: $0.1, value: $0.2) }
    }
    private func marginBoxes(_ p: Int, _ c: Canvas, _ painter: Painter, _ named: [(page: Int, name: String, value: String)]) {
        var boxes: [String: [Declaration]] = [:]
        for r in rules where r.selector.isEmpty && matches(r, p) { for (n, d) in r.margins { boxes[n, default: []] += d } }
        for r in rules where !r.selector.isEmpty && matches(r, p) { for (n, d) in r.margins { boxes[n, default: []] += d } }
        guard let root = document.root.children.first(where: \.isElement), let base = root.style else { return }
        let body = root.children.first { $0.name == "body" }?.style ?? base
        for (name, d) in boxes.sorted(by: { $0.key < $1.key }) {
            let s0 = document.resolver.style(d, parent: body, node: root)
            guard let content = s0.content else { continue }
            var text = ""
            for i in content {
                switch i {
                case .text(let t): text += t
                case .counter("page", let st): text += CounterStyle.format(p + 1, st)
                case .counter("pages", let st): text += CounterStyle.format(pageCount, st)
                case .string(let n):
                    // The first value set on the page, or the last one before it.
                    text += named.first { $0.page == p && $0.name == n }?.value ?? named.last { $0.page < p && $0.name == n }?.value ?? ""
                default: break
                }
            }
            if text.isEmpty { continue }
            var s = s0
            s.display = Display(outer: .block, inner: .flowRoot)
            if !d.contains(where: { $0.name == "text-align" }) { s.inh.textAlign = name.hasSuffix("center") ? .center : name.hasSuffix("right") ? .right : .left }
            let b = Box(.block, nil, s), t = Box(.text, nil, s)
            t.text = text.unicodeScalars.map(\.value)
            b.append(t)
            let l = document.layouter!
            l.layout(b, Space(cbW: flowW, cbH: nil))
            let top = name.hasPrefix("top")
            let area = top ? margins.t : margins.b, y0 = top ? 0 : pageHeight - margins.b
            l.placeAt(b, margins.l, y0 + (area - b.h) / 2)
            painter.paintAlone(b)
        }
    }
    func draw(_ p: Int, _ c: Canvas, _ named: [(page: Int, name: String, value: String)]) {
        guard let root = document.boxRoot else { return }
        let painter = Painter(document.layouter, c, images: document.images)
        c.save()
        c.save()
        // Page backgrounds cover the sheet; contents are cut at the page's share of the flow.
        c.concat(.translate(margins.l, margins.t))
        let top = Double(p) * flowH
        painter.canvasBackground(root, Rect(-margins.l, -margins.t, pageWidth, pageHeight))
        c.clip(.rect(Rect(-margins.l, p == 0 ? -margins.t : 0, pageWidth, flowH + (p == 0 ? margins.t : 0))), evenOdd: false)
        c.concat(.translate(0, -top))
        painter.paintAlone(root)
        c.restore()
        c.save()
        c.concat(.translate(margins.l, margins.t - top))
        if let list = notes[p], let f = list.first {
            c.fill(.rect(Rect(0, f.absY - f.mT - Self.noteGap * 0.55, flowW * 0.25, 0.75)), .color(f.style.inh.color), evenOdd: false)
            for n in list { painter.paintAlone(n) }
        }
        c.restore()
        marginBoxes(p, c, painter, named)
        c.restore()
    }
    public func pdf(title: String) -> [UInt8] {
        let w = PDFWriter(), named = strings()
        for p in 0..<pageCount {
            let c = PDFCanvas(w, width: pageWidth, height: pageHeight)
            draw(p, c, named)
            c.finishPage()
        }
        return w.finish(title: title)
    }
    public func png(page p: Int, scale: Double = 1) -> Bitmap {
        let c = RasterCanvas(width: Int((pageWidth * scale).rounded()), height: Int((pageHeight * scale).rounded()), scale: scale, background: RGBA(1, 1, 1))
        draw(p, c, strings())
        return c.bitmap()
    }
}
