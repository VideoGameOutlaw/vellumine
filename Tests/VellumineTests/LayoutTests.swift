import Testing
@testable import Vellumine

/// Cases worked by hand from the specifications, with the square font at 10px.
@Suite struct LayoutTests {
    @Test func marginCollapsing() {
        var d = layout("<div style='margin:10px'><div id=a style='margin:30px 0 20px;height:5px'></div><div id=b style='margin:-8px 0 0;height:5px'></div></div><div id=c style='height:1px'></div>")
        #expect(box(d, "a")[1] == 30)
        #expect(box(d, "b")[1] == 47)          // 35 + 20 - 8
        #expect(box(d, "c")[1] == 62)
        d = layout("<div id=p style='border-top:1px solid'><p id=a style='margin:10px 0'></p><p id=b style='margin:15px 0;height:2px'></p></div>")
        #expect(box(d, "a")[1] == 11)
        #expect(box(d, "b")[1] == 16)          // The empty box collapses through.
        #expect(box(d, "p") == [0, 0, 800, 18])
    }
    @Test func floats() {
        let d = layout("<div style='width:100px'><div id=a style='float:left;width:60px;height:20px'></div><div id=b style='float:left;width:50px;height:10px'></div><div id=c style='float:right;width:30px;height:15px'></div>xxx xxx</div><div id=e style='clear:both;height:1px'></div>")
        #expect(box(d, "a") == [0, 0, 60, 20])
        #expect(box(d, "b") == [0, 20, 50, 10])
        #expect(box(d, "c") == [70, 20, 30, 15])
        #expect(box(d, "e")[1] == 35)
    }
    @Test func inlineFormatting() {
        let d = layout("<div id=p style='width:65px;line-height:20px'>xxx <span id=s style='padding:0 5px;border:1px solid'>xx</span> xxxx</div>")
        #expect(box(d, "s") == [40, 4, 32, 12].map { $0 } || box(d, "s") == [0, 24, 32, 12])
        #expect(box(d, "p")[3] == 60)
        let v = layout("<div style='line-height:20px'>x<b id=a style='font-weight:400;vertical-align:5px'>x</b><i id=b style='font-style:normal;vertical-align:sub'>x</i><u id=c style='vertical-align:top'>x</u></div>")
        #expect(box(v, "a")[1] == 5)           // Text top 10, baseline 18 in a line that grew by 5 above.
        #expect(box(v, "b")[1] == 13)          // Lowered by a fifth of the font size plus one.
        #expect(box(v, "c")[1] == 5)
    }
    @Test func justification() {
        let d = layout("<div style='width:100px;text-align:justify'>xx <span id=a>xx</span> <span id=b>xx</span> xxxxx</div>")
        #expect(box(d, "a")[0] == 40)          // 100 - 60 = 40, over two gaps of 10 each.
        #expect(box(d, "b")[0] == 80)
    }
    @Test func absolute() {
        let d = layout("<div style='position:relative;width:200px;height:100px;border:5px solid'><i id=a style='position:absolute;left:10px;right:20px;top:25%;height:10px'></i><i id=b style='position:absolute;inset:0;margin:auto;width:50px;height:20px'></i><i id=c style='position:absolute;right:0;bottom:0'>xxx</i></div>")
        #expect(box(d, "a") == [15, 30, 170, 10])
        #expect(box(d, "b") == [80, 45, 50, 20])
        #expect(box(d, "c") == [175, 95, 30, 10])
    }
    /// The worked example of section 9.7: frozen items give their share to the others.
    @Test func flexResolution() {
        let d = layout("<div style='display:flex;width:300px'><i id=a style='flex:1 1 0;max-width:40px'></i><i id=b style='flex:1 1 0'></i><i id=c style='flex:2 1 0;min-width:180px'></i></div>")
        #expect(box(d, "a")[2] == 40 && box(d, "b")[2] == 80 && box(d, "c")[2] == 180)
        let s = layout("<div style='display:flex;width:100px'><i id=a style='flex:0 1 100px;min-width:0'></i><i id=b style='flex:0 3 100px;min-width:0'></i></div>")
        #expect(box(s, "a")[2] == 75 && box(s, "b")[2] == 25)
        let w = layout("<div style='display:flex;flex-wrap:wrap;width:100px;height:100px'><i id=a style='width:60px'></i><i id=b style='width:60px'></i></div>")
        #expect(box(w, "b") == [0, 50, 60, 50])
        let m = layout("<div style='display:flex;width:100px'><i id=a style='width:10px;margin-left:auto'></i><i id=b style='width:10px;margin:0 auto'></i></div>")
        #expect(abs(box(m, "a")[0] - 26.667) < 0.01 && abs(box(m, "b")[0] - 63.333) < 0.01)
    }
    @Test func flexBaselines() {
        let d = layout("<div id=p style='display:flex;align-items:baseline'><i id=a style='font:20px/1 Vellumine Square'>x</i><i id=b style='padding-top:30px'>x</i></div>")
        #expect(box(d, "a")[1] == 22)          // Baselines at 16 and 38.
        #expect(box(d, "p")[3] == 42)
    }
    @Test func gridTracks() {
        let d = layout("<div style='display:grid;width:400px;gap:10px;grid-template:\"a a b\" 20px \"c d b\" auto / 100px 1fr 2fr'><i id=a style='grid-area:a'></i><i id=b style='grid-area:b'></i><i id=c style='grid-area:c;height:30px'></i><i id=e style='grid-area:d'></i></div>")
        #expect(abs(box(d, "a")[2] - 203.333) < 0.01)
        #expect(abs(box(d, "b")[0] - 213.333) < 0.01 && box(d, "b")[3] == 60)
        #expect(box(d, "e")[0] == 110 && box(d, "e")[3] == 30)
        let f = layout("<div style='display:grid;width:330px;grid-template-columns:repeat(auto-fill,minmax(100px,1fr))'><i id=a></i><i></i><i></i><i id=b></i></div>")
        #expect(box(f, "a")[2] == 110 && box(f, "b")[0] == 0)
        let i = layout("<div style='display:grid;width:300px;grid-template-columns:min-content max-content auto'><i id=a>xx xxx</i><i id=b>xx xxx</i><i id=c>x</i></div>")
        #expect(box(i, "a")[2] == 30 && box(i, "b")[2] == 60 && box(i, "c")[2] == 210)
    }
    @Test func gridPlacement() {
        let d = layout("<div style='display:grid;grid-template-columns:repeat(3,20px);grid-auto-rows:10px;grid-auto-flow:row dense'><i id=a style='grid-column:span 2'></i><i id=b style='grid-column:span 2'></i><i id=c></i><i id=e style='grid-column:-2/-1;grid-row:4'></i></div>")
        #expect(box(d, "b") == [0, 10, 40, 10])
        #expect(box(d, "c") == [40, 0, 20, 10])
        #expect(box(d, "e") == [40, 30, 20, 10])
    }
    @Test func tables() {
        let d = layout("<table style='border-spacing:0;width:300px'><tr><td id=a style='padding:0;width:100px'></td><td id=b style='padding:0'>x</td></tr><tr><td id=c colspan=2 style='padding:0;height:7px'></td></tr></table>")
        #expect(box(d, "a")[2] == 100 && box(d, "b")[2] == 200 && box(d, "c") == [0, 10, 300, 7])
        let k = layout("<table id=t style='border-collapse:collapse;border:6px solid'><tr><td id=a style='border:2px solid;padding:0'>xx</td><td style='border:10px solid;padding:0'>x</td></tr></table>")
        #expect(box(k, "t")[2] == 56)          // Borders 6, 10 and 10 around contents of 20 and 10.
        let f = layout("<table style='table-layout:fixed;width:200px;border-spacing:0'><tr><td id=a style='padding:0;width:30px'>xxxxxxxxxx</td><td id=b style='padding:0'></td></tr></table>")
        #expect(box(f, "a")[2] == 30 && box(f, "b")[2] == 170)
    }
    @Test func multiColumn() {
        let d = layout("<div style='columns:2;column-gap:20px;width:220px'><p id=a style='margin:0;height:30px;break-inside:avoid'></p><p id=b style='margin:0;height:30px;break-inside:avoid'></p></div><div id=e></div>")
        #expect(box(d, "a") == [0, 0, 100, 30])
        #expect(box(d, "b") == [120, 0, 100, 30])
        #expect(box(d, "e")[1] == 30)
    }
    @Test func writingModes() {
        let d = layout("<div style='writing-mode:vertical-rl;width:100px;height:60px'><p id=a style='margin:0 5px 0 0'>xxx xxx</p><p id=b style='margin:0'>x</p></div>")
        #expect(box(d, "a") == [75, 0, 20, 60])
        #expect(box(d, "b") == [65, 0, 10, 60])
    }
    @Test func aspectAndCounters() {
        let d = layout("<div id=a style='width:100px;aspect-ratio:4/1'></div><canvas id=b width=40 height=20 style='width:80px;display:block'></canvas>")
        #expect(box(d, "a")[3] == 25 && box(d, "b")[3] == 40)
        #expect(CounterStyle.format(1994, "upper-roman") == "MCMXCIV" && CounterStyle.format(28, "lower-alpha") == "ab")
        let c = layout("<style>section{counter-reset:s} h2::before{counter-increment:s;content:counter(s)'.'}</style><section><h2 id=a style='display:inline-block'>x</h2><br><h2 id=b style='display:inline-block'>x</h2></section>")
        #expect(box(c, "a")[2] == box(c, "b")[2])
    }
    @Test func sticky() {
        let d = layout("<div style='overflow:hidden;height:100px;position:relative'><div style='height:300px'><div style='height:180px'></div><i id=a style='display:block;position:sticky;bottom:10px;height:20px'></i></div></div>")
        #expect(box(d, "a")[1] == 70)
    }
    @Test func pages() {
        let html = reset + "<style>@page{size:100px 100px;margin:10px} p{margin:0;height:30px;break-inside:avoid} h2{break-before:page;margin:0;font-size:10px}</style><p id=a></p><p></p><p id=b></p><h2 id=c>x</h2>"
        let d = PagedDocument(html: html, fonts: FontSet())
        d.layout()
        #expect(d.pageCount == 3)
        #expect(box(d.document, "b")[1] == 80 && box(d.document, "c")[1] == 160)
        let pdf = d.pdf(title: "t")
        #expect(String(decoding: pdf.prefix(8), as: UTF8.self) == "%PDF-1.7")
    }
    @Test func orphansAndWidows() {
        let text = (0..<5).map { _ in "xxxxx" }.joined(separator: " ")
        // Four lines fit beside 60px of content; the last line alone would be a widow.
        let d = PagedDocument(html: reset + "<style>@page{size:80px 100px;margin:0} p{margin:0;orphans:2;widows:2}</style><div style='height:60px'></div><p>\(text)</p>", fonts: FontSet())
        d.layout()
        var ys: [Double] = []
        d.document.boxRoot!.walk { for l in $0.lines { ys.append(l.rect.y + $0.absY) } }
        #expect(ys == [60, 70, 80, 100, 110])
    }
}
