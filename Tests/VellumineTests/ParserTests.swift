import Testing
@testable import Vellumine

@Suite struct ParserTests {
    @Test func adoptionAgency() {
        #expect(dom("<!doctype html><p>1<b>2<i>3</b>4</i>5</p>") == """
        | <!DOCTYPE html>
        | <html>
        |   <head>
        |   <body>
        |     <p>
        |       "1"
        |       <b>
        |         "2"
        |         <i>
        |           "3"
        |       <i>
        |         "4"
        |       "5"

        """)
        #expect(dom("<a><p></a></p>").contains("|     <a>\n|     <p>\n|       <a>\n"))
    }
    @Test func fosterParenting() {
        #expect(dom("<!doctype html><table>a<tr>b<td>c</table>d").contains("""
        |   <body>
        |     "ab"
        |     <table>
        |       <tbody>
        |         <tr>
        |           <td>
        |             "c"
        |     "d"
        """))
    }
    @Test func templatesAndForeign() {
        #expect(dom("<template><tr><td>x</template>").contains("|     <template>\n|       content\n|         <tr>\n|           <td>\n|             \"x\""))
        #expect(dom("<svg viewbox='0 0 1 1'><foreignobject><p>x</svg>y").contains("|     <svg svg>\n|       viewBox=\"0 0 1 1\"\n|       <svg foreignObject>\n|         <p>"))
    }
    @Test func entities() {
        #expect(dom("&amp;&lt;&notit;&#x41;&#128;&copy=1").contains("\"&<¬it;A€©=1\""))
        #expect(dom("<a href='?a&copy=1&amp;b'>").contains("href=\"?a&copy=1&b\""))
        #expect(Entities.map.count == 2231)
    }
    @Test func cssSyntax() {
        #expect(CSSTokenizer.parse("a\\31 b/**/url( x )U") == [.ident("a1b"), .url("x"), .ident("U")])
        #expect(CSSTokenizer.parse("1.5e2px -3% +.5") == [.dim(150, "px", int: false), .ws, .percent(-3), .ws, .number(0.5, int: false, signed: true)])
        let (d, _) = StyleSheet.declarations(CSSTokenizer.parse("color:red;;bad;width: 3px !important;--x:{a;b}"))
        #expect(d.map(\.name) == ["color", "width", "--x"])
        #expect(d[1].important)
    }
    @Test(arguments: [("a#b.c[d]", 1, 2, 1), (":is(#a,b) c", 1, 0, 1), (":where(#a) c", 0, 0, 1), (":not(.a,#b)", 1, 0, 0), ("li:nth-child(2n+1 of .x)::before", 0, 2, 2)])
    func specificity(_ s: String, _ a: Int, _ b: Int, _ c: Int) {
        let l = Selector.parseList(trimWS(CSSTokenizer.parse(s)))!
        #expect(l[0].spec == (a, b, c))
    }
    @Test func selectorMatching() {
        let d = layout("<ul><li id=a class='x y'>1<li id=b>2<li id=c lang=en-GB><b></b></ul><p id=p></p>")
        func ids(_ s: String) -> [String] { d.selectAll(s).compactMap(\.id) }
        #expect(ids("li:nth-child(odd)") == ["a", "c"])
        #expect(ids("li:nth-last-child(-n+2)") == ["b", "c"])
        #expect(ids("li:has(> b)") == ["c"])
        #expect(ids("li:has(+ .nope), .x ~ li") == ["b", "c"])
        #expect(ids("[lang|=en], [class~=y], p:empty") == ["a", "c", "p"])
        #expect(ids("li:not(.x, :last-child)") == ["b"])
        #expect(ids("ul > :is(.x, #c) + li") == ["b"])
        #expect(Selector.parseList(trimWS(CSSTokenizer.parse("a:nope"))) == nil)
    }
    @Test(arguments: ["odd", "even", "3", "n", "-n+3", "2n - 1", "+4n"]) func anb(_ s: String) {
        let want: [String: (Int, Int)] = ["odd": (2, 1), "even": (2, 0), "3": (0, 3), "n": (1, 0), "-n+3": (-1, 3), "2n - 1": (2, -1), "+4n": (4, 0)]
        let g = Selector.anb(trimWS(CSSTokenizer.parse(s)))
        #expect(g! == want[s]!)
    }
    @Test func cascade() {
        let d = layout("""
        <style>@layer a, b; @layer b { #x { width: 10px; height: 1px !important } } @layer a { #x { width: 20px; height: 2px !important } }
        :root { --w: 7px; --c: var(--d, 3px) } #y { width: calc(var(--w) * 2 + min(10px, 1em)); height: var(--c) }
        #z { width: 5px; width: nonsense } #q { width: var(--none); } div { width: 9px }
        @media (min-width: 900px) { #x { width: 99px } } @supports (display: grid) and (not (foo: bar)) { #z { height: 4px } }</style>
        <div id=x></div><div id=y></div><div id=z></div><div id=q></div>
        """)
        // Unlayered rules beat layers; among important rules the first layer wins.
        #expect(box(d, "x")[2] == 9 && box(d, "x")[3] == 2)
        #expect(box(d, "y")[2] == 24 && box(d, "y")[3] == 3)
        #expect(box(d, "z")[2] == 5 && box(d, "z")[3] == 4)
        #expect(box(d, "q")[2] == 800)
    }
    @Test func cascadeKeywordsAndCycles() {
        let d = layout("<style>section{width:300px} #a{width:inherit} #b{width:initial;display:revert} #c{--a:var(--b);--b:var(--a);width:var(--a,50px)} #d{width:40px} @layer l{#d{width:60px;width:revert-layer}}</style><section><div id=a></div><div id=b></div><div id=c></div><div id=d></div></section>")
        #expect(box(d, "a")[2] == 300)
        #expect(box(d, "b")[2] == 300)
        #expect(box(d, "c")[2] == 50)
        #expect(box(d, "d")[2] == 40)
    }
    @Test func containerQueries() {
        let d = layout("<style>.c{container-type:inline-size;width:300px} .w{width:500px} p{margin:0;height:5px} @container (min-width: 400px){p{height:50px}}</style><div class=c><p id=a></p></div><div class='c w'><p id=b></p></div>")
        #expect(box(d, "a")[3] == 5)
        #expect(box(d, "b")[3] == 50)
    }
    /// Arbitrary bytes must neither crash nor hang.
    @Test func fuzz() {
        let bits = ["<div", ">", "</", "<table>", "<b>", "</b>", "<svg>", "<style>", "</style>", "&", "&#", "{", "}", "(", ")", "[", ";", ":", "a", "calc(", "var(--x)", "url(", "\"", "'", "\\", "/*", "*/", "@media", "!important", "<!--", "-->", "<template>",
            " style=\"", "width:", "1e9px", "-5%", "grid-template-columns:repeat(9,1fr)", "display:flex", "display:table-cell", "float:left", "position:absolute", "columns:3", "\u{0}", "א", "\u{202E}", "\n", "::before", "content:", "counter(x)", "\u{FFFF}", "line-height:0", "font-size:0"]
        for seed in 0..<600 {
            var r = RNG(seed), s = ""
            for _ in 0..<r.int(1, 60) { s += r.pick(bits) }
            let d = Document(html: s + "<style>" + s + "</style><p style='" + s + "'>" + s, viewport: Viewport(width: 200, height: 100))
            d.layout()
            #expect(d.contentSize.width >= 200)
        }
    }
    /// Deep input ends in bounded trees. The recursion needs the stack of a main thread, so it gets one.
    @Test func deepNesting() {
        onBigStack {
            let d = layout(String(repeating: "<div><span>", count: 3000) + "x")
            #expect(d.root.first { $0.name == "span" } != nil)
            _ = Selector.parseList(CSSTokenizer.parse(String(repeating: ":is(", count: 5000)))
            _ = layout("<div style='width:" + String(repeating: "calc(", count: 4000) + "1px'>")
        }
    }
}
