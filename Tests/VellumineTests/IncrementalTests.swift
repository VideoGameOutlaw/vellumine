import Testing
@testable import Vellumine

@Suite struct IncrementalTests {
    static func block(_ r: inout RNG, _ d: Int) -> String {
        var s = ""
        s += r.pick(["", "", "display:flex", "display:grid;grid-template-columns:1fr 1fr", "overflow:hidden", "float:left", "display:inline-block", "position:relative", "position:absolute;left:5px"])
        if r.chance(0.4) { s += ";padding:\(r.int(0, 9))px" }
        if r.chance(0.3) { s += ";margin:\(r.int(0, 9))px" }
        if r.chance(0.3) { s += ";width:\(r.int(30, 120))px" }
        let inner = d > 0 && r.chance(0.75) ? (0..<r.int(1, 4)).map { _ in block(&r, d - 1) }.joined() : r.words(r.int(1, 5))
        return "<div class='\(r.pick(["a", "b", "c"]))' style='\(s)'>\(inner)</div>"
    }
    static let css = "<style>.a{height:20px}.b+.c{margin-top:7px}.c:nth-child(odd){padding:3px}.a .b{font-size:14px}.d{width:70px;height:33px}.d>div{display:none}</style>"

    func allBoxes(_ d: Document) -> [Document.BoxInfo?] {
        var out: [Document.BoxInfo?] = []
        d.root.walk { if $0.isElement { out.append(d.bounds(of: $0)) } }
        return out
    }
    /// Serialises enough of the tree to build a fresh document from it.
    func html(_ n: Node) -> String {
        switch n.kind {
        case .text: return n.data
        case .element: return "<\(n.name)" + n.attributes.map { " \($0.name)='\($0.value)'" }.joined() + ">" + n.children.map(html).joined() + "</\(n.name)>"
        default: return ""
        }
    }
    /// After random edits an update must give the same boxes as a layout from scratch, while doing less work.
    @Test func equalsFullLayout() {
        var saved = 0, total = 0
        for seed in 0..<60 {
            var r = RNG(seed)
            let body = (0..<5).map { _ in Self.block(&r, 3) }.joined()
            let d = Document(html: reset + Self.css + body, viewport: Viewport(width: 400, height: 300))
            d.layout()
            for _ in 0..<6 {
                var els: [Node] = []
                d.root.walk { if $0.name == "div" { els.append($0) } }
                let n = r.pick(els)
                switch r.int(0, 4) {
                case 0: n.setAttr("class", r.pick(["a", "b", "c", "d", ""]))
                case 1: n.setAttr("style", "width:\(r.int(10, 200))px;padding:\(r.int(0, 8))px")
                case 2: if let t = n.children.first(where: { $0.kind == .text }) { t.data = r.words(r.int(1, 9)) }
                case 3: let k = Node(.element, "div"); k.append(Node(.text, r.words(3))); n.append(k)
                default: if els.count > 4, n.parent?.name == "div" { n.detach() }
                }
                let c0 = d.layoutCount
                d.update()
                let work = d.layoutCount - c0
                let fresh = Document(html: "<!doctype html>" + d.root.children.filter(\.isElement).map(html).joined(), viewport: Viewport(width: 400, height: 300))
                fresh.layout()
                saved += fresh.layoutCount - work; total += fresh.layoutCount
                let same = allBoxes(d) == allBoxes(fresh)
                #expect(same, "seed \(seed)")
            }
        }
        #expect(saved > 0)
        print("incremental layout skipped \(saved) of \(total) formatting contexts")
    }
}
