/// A parsed, styled and laid out document.
public final class Document {
    public let root: Node
    public private(set) var viewport: Viewport
    public let fonts: FontSet
    let images: (String) -> Bitmap?
    let resolver: StyleResolver
    var layouter: Layouter!
    var boxRoot: Box?
    var builder: BoxBuilder!
    var footnotes: [Box] = []
    /// The size of a page box when paginating.
    var pageFlow: FlowInfo?

    public init(html: String, viewport: Viewport, fonts: FontSet = FontSet(), images: @escaping (String) -> Bitmap? = { _ in nil }) {
        root = HTMLParser.parse(html)
        self.viewport = viewport; self.fonts = fonts; self.images = images
        var s = StyleSheet()
        root.walk { n in if n.isElement, n.name == "style", n.ns == .html { s.add(n.textContent) } }
        resolver = StyleResolver(author: s, viewport: viewport)
        let fs = fonts
        resolver.chWidth = { st in let f = fs.match(st.inh); return f.advances[f.glyph(48)] * st.inh.fontSize / f.unitsPerEm }
        resolver.exHeight = { st in let f = fs.match(st.inh); return (f.xHeight > 0 ? f.xHeight / f.unitsPerEm : 0.5) * st.inh.fontSize }
    }

    /// Styles and lays out everything from scratch.
    public func layout() {
        rebuild(reuse: nil)
        // Container queries depend on sizes, so style and layout alternate until the sizes settle.
        if resolver.usesContainers {
            for _ in 0..<4 {
                let before = resolver.containerSizes
                collectContainers()
                if before.count == resolver.containerSizes.count, before.allSatisfy({ k, v in resolver.containerSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }) { break }
                rebuild(reuse: nil)
            }
        }
    }
    private func rebuild(reuse: BoxBuilder?) {
        builder = BoxBuilder(resolver, images: images)
        builder.previous = reuse
        boxRoot = builder.build(root)
        footnotes = builder.footnotes
        run()
    }
    private func run() {
        guard let b = boxRoot else { return }
        let old = layouter?.layoutCount ?? 0
        layouter = Layouter(fonts: fonts, viewport: viewport)
        layouter.layoutCount = old
        layouter.icb = b
        layouter.page = pageFlow
        layouter.layout(b, Space(cbW: viewport.width, cbH: viewport.height, forceW: viewport.width))
        layouter.finalize(b)
    }
    /// Restyles and lays out only what changed since the last layout.
    public func update() {
        guard boxRoot != nil, !resolver.usesContainers, !resolver.usesRelational else { layout(); return }
        rebuild(reuse: builder)
    }
    /// How many formatting contexts have been laid out so far.
    public var layoutCount: Int { layouter?.layoutCount ?? 0 }

    private func collectContainers() {
        resolver.containerSizes = [:]
        boxRoot?.walk { b in if let n = b.node, b.style.containerType != "normal" { resolver.containerSizes[ObjectIdentifier(n)] = (b.contentW, b.contentH) } }
    }

    public struct BoxInfo: Sendable, Equatable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    }

    /// The bounding client rectangle of an element; nil without a box.
    public func bounds(of n: Node) -> BoxInfo? {
        guard let b = builder?.boxes[ObjectIdentifier(n)] else { return nil }
        return bounds(b)
    }
    func bounds(_ b: Box) -> BoxInfo? {
        let rs = layouter.rects(b)
        guard let f = rs.first else { return BoxInfo(x: 0, y: 0, width: 0, height: 0) }
        // Like getBoundingClientRect, the union skips empty rectangles when there are others.
        let u = rs.dropFirst().reduce(f) { $0.isEmpty ? $1 : $1.isEmpty ? $0 : $0.union($1) }
        return BoxInfo(x: u.x, y: u.y, width: u.w, height: u.h)
    }
    /// Full scrollable size of the document.
    public var contentSize: (width: Double, height: Double) {
        var w = viewport.width, h = 0.0
        boxRoot?.walk { b in
            if b.kind == .block || b.kind == .replaced, b.offsetParent != nil { for r in layouter.rects(b) { w = max(w, r.right); h = max(h, r.bottom + (b.parent === boxRoot ? b.mB : 0)) } }
        }
        return (w, h)
    }
    public func selectAll(_ selector: String) -> [Node] {
        guard let l = Selector.parseList(trimWS(CSSTokenizer.parse(selector))) else { return [] }
        var out: [Node] = []
        root.walk { n in if n.isElement, l.contains(where: { $0.pseudo == nil && $0.matches(n) }) { out.append(n) } }
        return out
    }
}
