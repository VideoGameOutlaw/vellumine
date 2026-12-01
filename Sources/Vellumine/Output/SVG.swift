func fmt(_ v: Double) -> String {
    if !v.isFinite { return "0" }
    let r = (v * 1000).rounded() / 1000
    if r == r.rounded(), abs(r) < 1e15 { return String(Int(r)) }
    return String(r)
}
extension Path {
    var svg: String {
        var s = ""
        for o in ops {
            switch o {
            case .move(let x, let y): s += "M\(fmt(x)) \(fmt(y))"
            case .line(let x, let y): s += "L\(fmt(x)) \(fmt(y))"
            case .cubic(let a, let b, let c, let d, let x, let y): s += "C\(fmt(a)) \(fmt(b)) \(fmt(c)) \(fmt(d)) \(fmt(x)) \(fmt(y))"
            case .close: s += "Z"
            }
        }
        return s
    }
}
func base64(_ d: [UInt8]) -> String {
    let t = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
    var o: [UInt8] = []
    o.reserveCapacity(d.count * 4 / 3 + 4)
    for i in stride(from: 0, to: d.count, by: 3) {
        let a = Int(d[i]), b = i + 1 < d.count ? Int(d[i + 1]) : 0, c = i + 2 < d.count ? Int(d[i + 2]) : 0
        o.append(t[a >> 2]); o.append(t[(a & 3) << 4 | b >> 4])
        o.append(i + 1 < d.count ? t[(b & 15) << 2 | c >> 6] : 61); o.append(i + 2 < d.count ? t[c & 63] : 61)
    }
    return String(decoding: o, as: UTF8.self)
}
/// The gradient as pixels, for outputs that cannot express it.
func rasterise(_ s: Shader, _ r: Rect, maxSide: Double = 900) -> Bitmap {
    let k = min(2, maxSide / max(r.w, r.h, 1)), w = max(1, Int((r.w * k).rounded(.up))), h = max(1, Int((r.h * k).rounded(.up)))
    var px = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let c = s.color(r.x + (Double(x) + 0.5) / Double(w) * r.w, r.y + (Double(y) + 0.5) / Double(h) * r.h), o = (y * w + x) * 4
        px[o] = UInt8((max(0, min(1, c.r)) * 255).rounded()); px[o + 1] = UInt8((max(0, min(1, c.g)) * 255).rounded()); px[o + 2] = UInt8((max(0, min(1, c.b)) * 255).rounded()); px[o + 3] = UInt8((max(0, min(1, c.a)) * 255).rounded())
    } }
    return Bitmap(width: w, height: h, px: px)
}
extension Path {
    var bounds: Rect {
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        flatten(Matrix()) { a, b, c, d in x0 = min(x0, a, c); x1 = max(x1, a, c); y0 = min(y0, b, d); y1 = max(y1, b, d) }
        return x0.isFinite ? Rect(x0, y0, x1 - x0, y1 - y0) : Rect(0, 0, 0, 0)
    }
}

/// Writes the drawing as SVG. Text becomes outlines, so no font is needed to view it.
final class SVGCanvas: Canvas {
    private struct State { var m = Matrix(); var clip: String? }
    private var out = "", defs = "", id = 0
    private var state = State(), stack: [State] = []
    /// The group that is open for the current matrix and clip. A clip on a lasting wrapper would isolate blending
    /// from what lies behind it, so clips are kept in page coordinates and applied to runs of drawing operations.
    private var run: State?
    private var glyphIDs: [String: String] = [:]
    private func next(_ p: String) -> String { id += 1; return p + String(id) }
    private func closeRun() { if run != nil { out += "</g></g>\n"; run = nil } }
    private func openRun() {
        if let r = run, r.m == state.m, r.clip == state.clip { return }
        closeRun()
        let c = state.clip.map { " clip-path=\"url(#\($0))\"" } ?? ""
        out += "<g\(c)><g\(transform(state.m))>\n"
        run = state
    }
    private func transform(_ m: Matrix) -> String {
        m == Matrix() ? "" : " transform=\"matrix(\([m.a, m.b, m.c, m.d, m.e, m.f].map(fmt6).joined(separator: " ")))\""
    }
    func save() { stack.append(state) }
    func restore() { if let s = stack.popLast() { state = s } }
    func concat(_ m: Matrix) { state.m = state.m.concat(m) }
    private func fmt6(_ v: Double) -> String { let r = (v * 1e6).rounded() / 1e6; return r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r) }
    func clip(_ p: Path, evenOdd: Bool) {
        let k = next("c"), parent = state.clip.map { " clip-path=\"url(#\($0))\"" } ?? ""
        defs += "<clipPath id=\"\(k)\"\(parent)><path d=\"\(p.svg)\"\(transform(state.m))\(evenOdd ? " clip-rule=\"evenodd\"" : "")/></clipPath>\n"
        state.clip = k
    }
    private func fillAttr(_ c: RGBA) -> String { "fill=\"\(c.rgbHex)\"" + (c.a < 1 ? " fill-opacity=\"\(fmt(c.a))\"" : "") }
    private func stops(_ s: Shader) -> String { s.stops.map { "<stop offset=\"\(fmt($0.0))\" stop-color=\"\($0.1.rgbHex)\"\($0.1.a < 1 ? " stop-opacity=\"\(fmt($0.1.a))\"" : "")/>" }.joined() }
    func fill(_ p: Path, _ paint: Paint, evenOdd: Bool) {
        let rule = evenOdd ? " fill-rule=\"evenodd\"" : ""
        switch paint {
        case .color(let c): if c.a > 0 { openRun(); out += "<path d=\"\(p.svg)\" \(fillAttr(c))\(rule)/>\n" }
        case .shader(let s):
            let k = next("g")
            if case .linear(let a, let b, let c, let d) = s.kind, !s.repeating {
                defs += "<linearGradient id=\"\(k)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(fmt(a))\" y1=\"\(fmt(b))\" x2=\"\(fmt(c))\" y2=\"\(fmt(d))\">\(stops(s))</linearGradient>\n"
            } else if case .radial(let x, let y, let rx, let ry) = s.kind, !s.repeating {
                defs += "<radialGradient id=\"\(k)\" gradientUnits=\"userSpaceOnUse\" cx=\"0\" cy=\"0\" r=\"1\" gradientTransform=\"matrix(\(fmt(rx)) 0 0 \(fmt(ry)) \(fmt(x)) \(fmt(y)))\">\(stops(s))</radialGradient>\n"
            } else {
                save(); clip(p, evenOdd: evenOdd)
                let r = p.bounds
                image(rasterise(s, r), r)
                restore()
                return
            }
            openRun()
            out += "<path d=\"\(p.svg)\" fill=\"url(#\(k))\"\(rule)/>\n"
        }
    }
    func glyphs(_ r: GlyphRun) {
        let k = r.size / r.font.unitsPerEm
        openRun()
        out += "<g \(fillAttr(r.color))>"
        for g in r.glyphs {
            let key = "\(r.font.family)/\(r.font.weight)/\(r.font.italic)/\(g.id)"
            var gid = glyphIDs[key]
            if gid == nil {
                gid = next("t"); glyphIDs[key] = gid
                defs += "<path id=\"\(gid!)\" d=\"\(Path.glyph(r.font.outlines[g.id], scale: 1, x: 0, y: 0).svg)\"/>\n"
            }
            out += "<use href=\"#\(gid!)\" transform=\"matrix(\(fmt6(k)) 0 0 \(fmt6(k)) \(fmt(g.x)) \(fmt(g.y)))\"/>"
        }
        out += "</g>\n"
    }
    func image(_ b: Bitmap, _ r: Rect) {
        openRun()
        out += "<image x=\"\(fmt(r.x))\" y=\"\(fmt(r.y))\" width=\"\(fmt(r.w))\" height=\"\(fmt(r.h))\" preserveAspectRatio=\"none\" href=\"data:image/png;base64,\(base64(PNG.encode(b)))\"/>\n"
    }
    func blurred(_ p: Path, _ color: RGBA, sigma: Double, evenOdd: Bool) {
        if color.a <= 0 { return }
        let rule = evenOdd ? " fill-rule=\"evenodd\"" : ""
        if sigma <= 0 { fill(p, .color(color), evenOdd: evenOdd); return }
        let k = next("f"), b = p.bounds, m = sigma * 3 + 2
        defs += "<filter id=\"\(k)\" filterUnits=\"userSpaceOnUse\" x=\"\(fmt(b.x - m))\" y=\"\(fmt(b.y - m))\" width=\"\(fmt(b.w + 2 * m))\" height=\"\(fmt(b.h + 2 * m))\"><feGaussianBlur stdDeviation=\"\(fmt(sigma))\"/></filter>\n"
        openRun()
        out += "<path d=\"\(p.svg)\" \(fillAttr(color)) filter=\"url(#\(k))\"\(rule)/>\n"
    }
    func beginGroup(opacity: Double, blend: BlendMode, filters: [FilterOp], color: RGBA) {
        closeRun()
        var a = opacity < 1 ? "opacity=\"\(fmt(opacity))\"" : ""
        a += " style=\"isolation:isolate\(blend != .normal ? ";mix-blend-mode:" + blend.rawValue : "")\""
        if !filters.isEmpty {
            let k = next("f")
            var f = ""
            for x in filters {
                switch x {
                case .blur(let s): f += "<feGaussianBlur stdDeviation=\"\(fmt(s))\"/>"
                case .drop(let s): let c = s.color.get(color); f += "<feDropShadow dx=\"\(fmt(s.x))\" dy=\"\(fmt(s.y))\" stdDeviation=\"\(fmt(s.blur / 2))\" flood-color=\"\(c.rgbHex)\" flood-opacity=\"\(fmt(c.a))\"/>"
                default: f += "<feColorMatrix type=\"matrix\" values=\"\((Filters.matrix(x) ?? []).map(fmt6).joined(separator: " "))\"/>"
                }
            }
            defs += "<filter id=\"\(k)\" x=\"-50%\" y=\"-50%\" width=\"200%\" height=\"200%\" color-interpolation-filters=\"sRGB\">\(f)</filter>\n"
            a += " filter=\"url(#\(k))\""
        }
        if let k = state.clip { a += " clip-path=\"url(#\(k))\"" }
        out += "<g \(a)>\n"
        save()
        // The clip of the group is on the group itself.
        state.clip = nil
    }
    func endGroup() {
        closeRun()
        out += "</g>\n"
        restore()
    }
    func document(_ w: Double, _ h: Double, _ extra: String = "") -> String {
        closeRun()
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(fmt(w))\" height=\"\(fmt(h))\" viewBox=\"0 0 \(fmt(w)) \(fmt(h))\">\n<defs>\n\(defs)</defs>\n\(out)\(extra)</svg>\n"
    }
}
