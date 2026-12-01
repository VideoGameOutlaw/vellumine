extension Document {
    /// Lays out when needed and paints the whole document.
    private func prepared() -> Box? {
        if boxRoot == nil { layout() }
        return boxRoot
    }
    private func size(fit: Bool) -> (Double, Double) {
        let s = contentSize
        return (viewport.width, fit ? max(1, s.height.rounded(.up)) : viewport.height)
    }
    /// Pixels on a white page. With `fit` the picture is as tall as the content, otherwise as the viewport.
    public func png(scale: Double = 1, fit: Bool = true) -> Bitmap {
        let root = prepared(), (w, h) = size(fit: fit)
        let W = min(16000, max(1, Int((w * scale).rounded()))), H = min(32000, max(1, Int((h * scale).rounded())))
        let c = RasterCanvas(width: W, height: H, scale: scale, background: RGBA(1, 1, 1))
        if let root { Painter(layouter, c, images: images).paint(root, area: Rect(0, 0, w, h)) }
        return c.bitmap()
    }
    public func svg(fit: Bool = true, inspect: Bool = false) -> String {
        let root = prepared(), (w, h) = size(fit: fit)
        let c = SVGCanvas()
        c.fill(.rect(Rect(0, 0, w, h)), .color(RGBA(1, 1, 1)), evenOdd: false)
        if let root { Painter(layouter, c, images: images).paint(root, area: Rect(0, 0, w, h)) }
        return c.document(w, h, inspect ? overlay() : "")
    }
    /// A single page as large as the document.
    public func pdf(title: String, fit: Bool = true) -> [UInt8] {
        let root = prepared(), (w, h) = size(fit: fit)
        let pdf = PDFWriter(), c = PDFCanvas(pdf, width: w, height: h)
        if let root { Painter(layouter, c, images: images).paint(root, area: Rect(0, 0, w, h)) }
        c.finishPage()
        return pdf.finish(title: title)
    }
    /// The box model of every block: margin, border, padding and content, drawn over the page.
    private func overlay() -> String {
        var s = ""
        func ring(_ o: Rect, _ i: Rect, _ col: String) {
            if o == i { return }
            s += "<path fill-rule=\"evenodd\" fill=\"\(col)\" fill-opacity=\"0.38\" d=\"\(Path.rect(o).cutting(.rect(i)).svg)\"/>\n"
        }
        boxRoot?.walk { b in
            guard let n = b.node, b.kind == .block || b.kind == .replaced, b !== boxRoot, b.style.inh.visible else { return }
            let r = b.borderRect
            if b.mT >= 0, b.mR >= 0, b.mB >= 0, b.mL >= 0 { ring(Rect(r.x - b.mL, r.y - b.mT, r.w + b.mL + b.mR, r.h + b.mT + b.mB), r, "#f0933a") }
            ring(r, b.paddingRect, "#e3c03a")
            ring(b.paddingRect, b.contentRect, "#6dbd5a")
            s += "<rect x=\"\(fmt(r.x + 0.5))\" y=\"\(fmt(r.y + 0.5))\" width=\"\(fmt(max(0, r.w - 1)))\" height=\"\(fmt(max(0, r.h - 1)))\" fill=\"none\" stroke=\"#3a6fd8\" stroke-opacity=\"0.55\"><title>\(n.name)\(n.id.map { "#" + $0.filter { $0.isLetter || $0.isNumber || $0 == "-" } } ?? "") \(fmt(r.w)) × \(fmt(r.h))</title></rect>\n"
        }
        return s
    }
}
