import Testing
@testable import Vellumine

/// Pairs of documents that must give identical pixels. Each template runs with many random values.
@Suite struct RefTests {
    typealias Pair = (String, String)
    static let templates: [(String, @Sendable (inout RNG) -> Pair)] = [
        ("margin shorthand", { r in let (a, b, c, d) = (r.int(0, 20), r.int(0, 20), r.int(0, 20), r.int(0, 20)); return (box("margin:\(a)px \(b)px \(c)px \(d)px"), box("margin-top:\(a)px;margin-right:\(b)px;margin-bottom:\(c)px;margin-left:\(d)px")) }),
        ("em and px", { r in let f = r.int(5, 20), k = r.int(1, 4); return (box("font-size:\(f)px;padding:\(k)em"), box("font-size:\(f)px;padding:\(k * f)px")) }),
        ("calc", { r in let a = r.int(1, 60), b = r.int(1, 30); return (box("width:calc((\(a)px + \(b)px) * 2 - \(b)px)"), box("width:\(2 * a + b)px")) }),
        ("clamp", { r in let a = r.int(1, 60), b = r.int(1, 60), c = r.int(1, 60); return (box("width:clamp(\(a)px,\(b)px,\(c)px)"), box("width:\(max(a, min(b, c)))px")) }),
        ("custom property", { r in let a = r.int(5, 90); return ("<div style='--w:\(a)px;--c:#35a'>" + box("width:var(--w);background:var(--c)") + "</div>", box("width:\(a)px;background:#35a")) }),
        ("auto margins", { r in let w = r.int(10, 150) / 2 * 2; return (box("width:\(w)px;margin:0 auto"), box("width:\(w)px;margin-left:\((180 - w) / 2)px")) }),
        ("justify-content center", { r in let w = r.int(5, 80) * 2; return ("<div style='display:flex;justify-content:center'>" + box("width:\(w)px") + "</div>", box("width:\(w)px;margin-left:\(90 - w / 2)px")) }),
        ("flex order", { r in let a = r.int(10, 50), b = r.int(10, 50); return ("<div style='display:flex'>" + box("width:\(a)px;order:2") + box("width:\(b)px;background:#a53") + "</div>", "<div style='display:flex'>" + box("width:\(b)px;background:#a53") + box("width:\(a)px") + "</div>") }),
        ("row reverse", { r in let a = r.int(10, 50), b = r.int(10, 50); return ("<div style='display:flex;flex-direction:row-reverse;justify-content:flex-end'>" + box("width:\(a)px") + box("width:\(b)px;background:#a53") + "</div>", "<div style='display:flex'>" + box("width:\(b)px;background:#a53") + box("width:\(a)px") + "</div>") }),
        ("flex fractions are grid fractions", { r in let a = r.int(1, 4), b = r.int(1, 4); return ("<div style='display:flex;width:\((a + b) * 12)px'>" + box("flex:\(a) 0 0px") + box("flex:\(b) 0 0px;background:#a53") + "</div>", "<div style='display:grid;width:\((a + b) * 12)px;grid-template-columns:\(a)fr \(b)fr'>" + box("") + box("background:#a53") + "</div>") }),
        ("grid lines and areas", { r in let a = r.int(10, 50), b = r.int(10, 50); return ("<div style='display:grid;grid-template:\"p q\" 20px / \(a)px \(b)px;justify-content:start'>" + box("grid-area:q") + "</div>", "<div style='display:grid;grid-template-columns:\(a)px \(b)px;grid-template-rows:20px;justify-content:start'>" + box("grid-column:2;grid-row:1") + "</div>") }),
        ("repeat", { r in let a = r.int(8, 30), g = r.int(0, 9); return ("<div style='display:grid;gap:\(g)px;grid-template-columns:repeat(3,\(a)px)'>" + box("") + box("") + box("") + "</div>", "<div style='display:flex;gap:\(g)px'>" + box("width:\(a)px") + box("width:\(a)px") + box("width:\(a)px") + "</div>") }),
        ("relative and absolute", { r in let x = r.int(0, 60), y = r.int(0, 60); return (box("position:relative;width:40px;left:\(x)px;top:\(y)px"), box("position:absolute;width:40px;left:\(x)px;top:\(y)px")) }),
        ("translate and left", { r in let x = r.int(0, 60), y = r.int(0, 60); return (box("width:40px;transform:translate(\(x)px,\(y)px)"), box("position:relative;width:40px;left:\(x)px;top:\(y)px")) }),
        ("quarter turns", { r in let w = r.int(5, 30) * 2; return (box("width:\(w)px;height:\(w)px;margin:40px;transform:rotate(90deg)"), box("width:\(w)px;height:\(w)px;margin:40px;transform:rotate(-270deg) scale(1)")) }),
        ("inset", { r in let a = r.int(0, 40), b = r.int(0, 40); return (box("position:absolute;inset:\(a)px \(b)px"), box("position:absolute;top:\(a)px;right:\(b)px;bottom:\(a)px;left:\(b)px")) }),
        ("logical properties", { r in let a = r.int(0, 30), b = r.int(0, 30); return (box("margin-inline:\(a)px \(b)px;padding-block:\(b)px \(a)px;inline-size:60px"), box("margin-left:\(a)px;margin-right:\(b)px;padding-top:\(b)px;padding-bottom:\(a)px;width:60px")) }),
        ("border box", { r in let p = r.int(0, 12), w = r.int(40, 90); return (box("box-sizing:border-box;height:\(24 + 2 * p)px;width:\(w)px;padding:\(p)px;border:2px solid #123"), box("width:\(w - 2 * p - 4)px;padding:\(p)px;border:2px solid #123")) }),
        ("selectors", { r in let w = r.int(10, 90); return ("<style>div:is(.a,#z):not(.b)>i:nth-child(2){display:block;height:20px;background:#35a;width:\(w)px}</style><div class=a><i></i><i></i><i></i></div>", "<div><i style='display:block;height:20px;background:#35a;width:\(w)px'></i></div>") }),
        ("nesting", { r in let w = r.int(10, 90); return ("<style>.a{& i{display:block;height:20px;background:#35a;&.k{width:\(w)px}}}</style><div class=a><i class=k></i></div>", "<style>.a i{display:block;height:20px;background:#35a}.a i.k{width:\(w)px}</style><div class=a><i class=k></i></div>") }),
        ("layers", { r in let w = r.int(10, 90); return ("<style>@layer x{i{width:5px!important}}i{display:block;height:20px;background:#35a}@layer y,z;@layer z{b{width:9px}}@layer y{b{width:99px}}</style><i></i><b style='display:block;height:9px;background:#000;width:\(w)px'></b>", "<i style='display:block;height:20px;background:#35a;width:5px'></i><b style='display:block;height:9px;background:#000;width:\(w)px'></b>") }),
        ("colour forms", { r in let (a, b, c) = (r.int(0, 255), r.int(0, 255), r.int(0, 255)); func h(_ v: Int) -> String { (v < 16 ? "0" : "") + String(v, radix: 16) }; return (box("background:rgb(\(a) \(b) \(c))"), box("background:#\(h(a))\(h(b))\(h(c))")) }),
        ("hsl", { r in let k = r.int(0, 5); return (box("background:hsl(\(k * 60) 100% 50%)"), box("background:\(["#f00", "#ff0", "#0f0", "#0ff", "#00f", "#f0f"][k])")) }),
        ("solid gradient", { r in let c = r.pick(["#f30", "#39c", "#2a7"]); return (box("background:linear-gradient(\(r.int(0, 360))deg,\(c),\(c))"), box("background:\(c)")) }),
        ("opacity and alpha", { r in let k = r.pick(["0.25", "0.5", "0.75"]); return (box("background:#357;opacity:\(k)"), box("background:rgb(51 85 119 / \(k))")) }),
        ("table elements", { r in let t = r.words(2), p = r.int(0, 8); return ("<table style='border-spacing:0'><tr><td style='padding:\(p)px'>\(t)<td style='padding:1px'>x</table>", "<div style='display:table'><div style='display:table-row'><div style='display:table-cell;padding:\(p)px;vertical-align:middle'>\(t)</div><div style='display:table-cell;padding:1px;vertical-align:middle'>x</div></div></div>") }),
        ("anonymous table parts", { r in let t = r.words(2); return ("<div style='display:table-cell;padding:3px'>\(t)</div>", "<div style='display:table'><div style='display:table-row'><div style='display:table-cell;padding:3px'>\(t)</div></div></div>") }),
        ("text align end", { r in let t = r.words(r.int(2, 12)); return ("<div style='text-align:end'>\(t)</div>", "<div style='text-align:right'>\(t)</div>") }),
        ("collapsed spaces", { r in let t = r.words(r.int(2, 12)); return ("<div>\n \(t.replacing(" ", with: " \n  ")) </div>", "<div>\(t)</div>") }),
        ("pre lines", { r in let a = r.words(1), b = r.words(1); return ("<div style='white-space:pre'>\(a)\n\(b)</div>", "<div>\(a)<br>\(b)</div>") }),
        ("wrapping and breaks", { r in let l = (0..<r.int(1, 5)).map { _ in String(repeating: "x", count: 8) }; return ("<div style='width:100px'>\(l.joined(separator: " "))</div>", "<div style='width:100px'>\(l.joined(separator: "<br>"))</div>") }),
        ("float and shrink", { r in let t = r.words(2); return ("<div style='float:left;background:#ccc;padding:2px'>\(t)</div>", "<div style='display:table;background:#ccc;padding:2px'>\(t)</div>") }),
        ("inline block", { r in let w = r.int(5, 60), h = r.int(8, 40); return ("<div style='line-height:0'><i style='display:inline-block;width:\(w)px;height:\(h)px;background:#35a;vertical-align:top'></i></div>", "<i style='display:block;width:\(w)px;height:\(h)px;background:#35a'></i>") }),
        ("radius", { r in let w = r.int(10, 40) * 2; return (box("width:\(w)px;height:\(w)px;border-radius:50%"), box("width:\(w)px;height:\(w)px;border-radius:999px")) }),
        ("box shadow as a box", { r in let x = r.int(1, 30); return (box("width:40px;margin:5px;box-shadow:\(x + 40)px 0 #c40"), "<div style='display:flex;margin:5px;gap:\(x)px'>" + box("width:40px") + box("width:40px;background:#c40") + "</div>") }),
        ("border as a triangle box", { r in let w = r.int(2, 14); return (box("width:40px;border:\(w)px solid #c40"), "<div style='width:40px;padding:\(w)px;background:#c40'>" + box("") + "</div>") }),
        ("media", { r in let w = r.int(10, 90); return ("<style>i{display:block;height:20px;background:#35a;width:5px}@media screen and (100px <= width < 200px){i{width:\(w)px}}</style><i></i>", box("width:\(w)px")) }),
        ("generated content", { r in let t = r.words(2); return ("<style>p{margin:0}p::before{content:'\(t) '}</style><p>x</p>", "<p style='margin:0'>\(t) x</p>") }),
        ("counters", { r in let n = r.int(1, 9); return ("<style>div{counter-reset:k \(n - 1)}p{margin:0;counter-increment:k}p::after{content:counters(k,'.')}</style><div><p></p></div>", "<p style='margin:0'>\(n)</p>") }),
        ("column span", { r in let h = r.int(5, 30); return ("<div style='columns:1'>" + box("height:\(h)px") + "</div>", box("height:\(h)px")) }),
        ("aspect ratio", { r in let w = r.int(10, 80) * 2; return (box("width:\(w)px;height:auto;aspect-ratio:2"), box("width:\(w)px;height:\(w / 2)px")) }),
        ("clip path as inset", { r in let a = r.int(1, 8); return (box("width:60px;height:40px;clip-path:inset(\(a)px)"), box("margin:\(a)px;width:\(60 - 2 * a)px;height:\(40 - 2 * a)px")) }),
    ]
    static func box(_ s: String) -> String { "<div style='height:20px;background:#35a;\(s)'></div>" }

    @Test(arguments: 0..<42) func identical(_ t: Int) {
        guard t < Self.templates.count else { return }
        let (name, make) = Self.templates[t]
        for seed in 0..<12 {
            var r = RNG(t * 1000 + seed)
            let (a, b) = make(&r)
            let same = pixels(a) == pixels(b)
            #expect(same, "\(name): \(a) | \(b)")
        }
    }
    @Test func count() { #expect(Self.templates.count * 12 >= 480) }
}
