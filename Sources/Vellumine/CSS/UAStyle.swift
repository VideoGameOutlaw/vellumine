/// The default style sheet, after the rendering section of the HTML standard.
enum UAStyle {
    static let sheet: StyleSheet = { var s = StyleSheet(); s.add(text); return s }()
    static let text = """
    head, link, meta, script, style, title, base, template, datalist, noembed, noframes, param, rp, area, source, track { display: none }
    [hidden] { display: none }
    html, body, div, p, address, article, aside, blockquote, center, dialog, dd, details, dl, dt, fieldset, figcaption, figure, footer, form, h1, h2, h3, h4, h5, h6, header,
    hgroup, hr, legend, listing, main, menu, nav, ol, optgroup, option, plaintext, pre, search, section, summary, ul, xmp { display: block }
    body { margin: 8px }
    p, blockquote, figure, listing, plaintext, pre, xmp, dl, ul, ol, menu { margin-block: 1em }
    blockquote, figure { margin-inline: 40px }
    dd { margin-inline-start: 40px }
    ul, ol, menu { padding-inline-start: 40px }
    :is(ul, ol, menu, dl) :is(ul, ol, menu, dl) { margin-block: 0 }
    ul, menu { list-style-type: disc } ol { list-style-type: decimal }
    :is(ul, ol, menu) ul { list-style-type: circle } :is(ul, ol, menu) :is(ul, ol, menu) ul { list-style-type: square }
    ul, ol, menu { counter-reset: list-item }
    li { display: list-item }
    h1 { font-size: 2em; margin-block: 0.67em; font-weight: bold }
    h2 { font-size: 1.5em; margin-block: 0.83em; font-weight: bold }
    h3 { font-size: 1.17em; margin-block: 1em; font-weight: bold }
    h4 { margin-block: 1.33em; font-weight: bold }
    h5 { font-size: 0.83em; margin-block: 1.67em; font-weight: bold }
    h6 { font-size: 0.67em; margin-block: 2.33em; font-weight: bold }
    b, strong, th { font-weight: bold }
    i, em, cite, dfn, var, address { font-style: italic }
    code, kbd, samp, tt, pre, listing, plaintext, xmp { font-family: monospace }
    pre, listing, plaintext, xmp { white-space: pre }
    small, sub, sup { font-size: smaller } big { font-size: larger }
    sub { vertical-align: sub } sup { vertical-align: super }
    u, ins { text-decoration: underline } s, strike, del { text-decoration: line-through }
    mark { background: yellow; color: black }
    a:link { color: #0000ee; text-decoration: underline }
    center { text-align: -internal-center }
    nobr { white-space: nowrap }
    hr { border: 1px inset gray; margin: 0.5em auto; overflow: hidden }
    table { display: table; box-sizing: border-box; border-spacing: 2px; border-collapse: separate; text-indent: 0 }
    caption { display: table-caption; text-align: center } colgroup { display: table-column-group } col { display: table-column }
    thead { display: table-header-group; vertical-align: middle } tbody { display: table-row-group; vertical-align: middle } tfoot { display: table-footer-group; vertical-align: middle }
    tr { display: table-row; vertical-align: inherit }
    td, th { display: table-cell; vertical-align: inherit; padding: 1px }
    th { text-align: -internal-center }
    img, canvas, svg { display: inline }
    fieldset { margin-inline: 2px; border: 2px groove silver; padding: 0.35em 0.75em 0.625em; min-width: min-content }
    q::before { content: open-quote } q::after { content: close-quote }
    ruby { display: inline } wbr { display: inline }
    input, button, textarea, select { display: inline-block }
    bdi, output { unicode-bidi: isolate } bdo { unicode-bidi: isolate-override }
    [dir=rtl] { direction: rtl } [dir=ltr] { direction: ltr }
    footnote-mark { vertical-align: super; font-size: 0.7em }
    """
    /// Attributes that map to style.
    static func presentational(_ n: Node) -> [Declaration] {
        var out: [Declaration] = []
        func add(_ p: String, _ css: String) { out.append(Declaration(name: p, value: trimWS(CSSTokenizer.parse(css)), important: false)) }
        func dim(_ a: String, _ p: String) {
            guard let v = n.attr(a)?.trimmed, let f = v.utf8.first, f >= 48 && f <= 57 else { return }
            let num = v.prefix { ($0 >= "0" && $0 <= "9") || $0 == "." }
            add(p, num + (v.dropFirst(num.count).hasPrefix("%") ? "%" : "px"))
        }
        switch n.name {
        case "img", "video", "iframe", "embed", "object", "svg": dim("width", "width"); dim("height", "height")
        case "table", "td", "th", "col", "tr":
            dim("width", "width"); dim("height", "height")
            if let c = n.attr("bgcolor") { add("background-color", c) }
            if n.name == "table" {
                if n.attr("border") != nil { add("border", (n.attr("border") == "0" ? "0" : "1px") + " outset gray") }
                if let s = n.attr("cellspacing") { add("border-spacing", s + "px") }
            }
            if n.name == "td" || n.name == "th" {
                var t = n.parent
                while let x = t, x.name != "table" { t = x.parent }
                if let p = t?.attr("cellpadding") { add("padding", p + "px") }
                if let b = t?.attr("border"), b != "0" { add("border", "1px inset gray") }
            }
            if let v = n.attr("valign") { add("vertical-align", v) }
            if let v = n.attr("align"), n.name != "table" { add("text-align", v) }
        case "font": if let c = n.attr("color") { add("color", c) }
        case "ol": if let t = n.attr("type") { add("list-style-type", ["a": "lower-alpha", "A": "upper-alpha", "i": "lower-roman", "I": "upper-roman"][t] ?? "decimal") }
        case "p", "div", "h1", "h2", "h3", "h4", "h5", "h6": if let v = n.attr("align") { add("text-align", v) }
        default: break
        }
        return out
    }
}
