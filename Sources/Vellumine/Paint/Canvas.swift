/// A gradient ready to evaluate in the coordinates of its box.
struct Shader: Sendable {
    enum Kind: Sendable { case linear(Double, Double, Double, Double), radial(Double, Double, Double, Double), conic(Double, Double, Double) }
    var kind: Kind
    /// Positions are 0 to 1 along the gradient; colours are straight alpha.
    var stops: [(Double, RGBA)]
    var repeating: Bool

    func color(_ x: Double, _ y: Double) -> RGBA {
        var t: Double
        switch kind {
        case .linear(let x0, let y0, let x1, let y1):
            let dx = x1 - x0, dy = y1 - y0, l = dx * dx + dy * dy
            t = l == 0 ? 0 : ((x - x0) * dx + (y - y0) * dy) / l
        case .radial(let cx, let cy, let rx, let ry):
            let u = (x - cx) / max(rx, 1e-9), v = (y - cy) / max(ry, 1e-9)
            t = (u * u + v * v).squareRoot()
        case .conic(let cx, let cy, let from):
            t = Trig.atan2(x - cx, cy - y) / (2 * .pi) - from / 360
            t -= t.rounded(.down)
        }
        return at(t)
    }
    func at(_ t0: Double) -> RGBA {
        guard let f = stops.first, let l = stops.last else { return .clear }
        var t = t0
        if repeating {
            let span = l.0 - f.0
            if span <= 0 { return l.1 }
            t = f.0 + (t - f.0) - ((t - f.0) / span).rounded(.down) * span
        }
        if t <= f.0 { return f.1 }
        if t >= l.0 { return l.1 }
        for i in 1..<stops.count where t < stops[i].0 {
            let a = stops[i - 1], b = stops[i], w = b.0 - a.0
            let k = w <= 0 ? 1 : (t - a.0) / w
            // Interpolation is premultiplied.
            let al = a.1.a + (b.1.a - a.1.a) * k
            if al <= 0 { return .clear }
            func m(_ p: Double, _ q: Double) -> Double { (p * a.1.a * (1 - k) + q * b.1.a * k) / al }
            return RGBA(m(a.1.r, b.1.r), m(a.1.g, b.1.g), m(a.1.b, b.1.b), al)
        }
        return l.1
    }
    var opaque: Bool { stops.allSatisfy { $0.1.a >= 1 } }
}
enum Paint: Sendable { case color(RGBA), shader(Shader) }

struct GlyphRun {
    var font: Font, size: Double, color: RGBA
    /// Glyph id, pen position and the character it stands for.
    var glyphs: [(id: Int, x: Double, y: Double, ch: UInt32)]
}

/// A drawing surface. Raster, SVG and PDF output implement it.
protocol Canvas: AnyObject {
    func save()
    func restore()
    func concat(_ m: Matrix)
    func clip(_ p: Path, evenOdd: Bool)
    func fill(_ p: Path, _ paint: Paint, evenOdd: Bool)
    func glyphs(_ r: GlyphRun)
    func image(_ b: Bitmap, _ r: Rect)
    /// A blurred shape, as for shadows. The shape is painted only inside `clip`.
    func blurred(_ p: Path, _ color: RGBA, sigma: Double, evenOdd: Bool)
    func beginGroup(opacity: Double, blend: BlendMode, filters: [FilterOp], color: RGBA)
    func endGroup()
}

/// The software rasteriser.
final class RasterCanvas: Canvas {
    private struct State { var m: Matrix; var rect: IRect; var mask: [Float]? }
    private struct Group { var surface: Surface; var opacity: Double; var blend: BlendMode; var filters: [FilterOp]; var scale: Double; var color: RGBA }
    private var state: State
    private var stack: [State] = []
    private var groups: [Group]
    let scale: Double

    init(width: Int, height: Int, scale: Double, background: RGBA) {
        let b = IRect(x: 0, y: 0, w: width, h: height)
        let s = Surface(b)
        if background.a > 0 { for i in 0..<(width * height) { s.px[i * 4] = Float(background.r * background.a); s.px[i * 4 + 1] = Float(background.g * background.a); s.px[i * 4 + 2] = Float(background.b * background.a); s.px[i * 4 + 3] = Float(background.a) } }
        groups = [Group(surface: s, opacity: 1, blend: .normal, filters: [], scale: 1, color: .black)]
        state = State(m: .scale(scale, scale), rect: b, mask: nil)
        self.scale = scale
    }
    func save() { stack.append(state) }
    func restore() { if let s = stack.popLast() { state = s } }
    func concat(_ m: Matrix) { state.m = state.m.concat(m) }

    /// Coverage of a path within the current clip.
    private func coverage(_ p: Path, _ evenOdd: Bool) -> (IRect, [Float])? {
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        var segs: [(Double, Double, Double, Double)] = []
        p.flatten(state.m) { a, b, c, d in
            segs.append((a, b, c, d))
            x0 = min(x0, a, c); x1 = max(x1, a, c); y0 = min(y0, b, d); y1 = max(y1, b, d)
        }
        guard x0.isFinite, x1.isFinite, y0.isFinite, y1.isFinite else { return nil }
        let r = IRect.cover(Rect(x0, y0, x1 - x0, y1 - y0)).intersect(state.rect)
        if r.w <= 0 || r.h <= 0 { return nil }
        var buf = CoverageBuffer(x0: r.x, y0: r.y, w: r.w, h: r.h)
        for s in segs { buf.line(s.0, s.1, s.2, s.3) }
        var c = buf.coverage(evenOdd: evenOdd)
        applyMask(&c, r)
        return (r, c)
    }
    private func applyMask(_ c: inout [Float], _ r: IRect) {
        guard let m = state.mask else { return }
        for y in 0..<r.h { for x in 0..<r.w { c[y * r.w + x] *= m[(y + r.y - state.rect.y) * state.rect.w + x + r.x - state.rect.x] } }
    }
    func clip(_ p: Path, evenOdd: Bool) {
        guard let (r, c) = coverage(p, evenOdd) else { state.rect = IRect(x: 0, y: 0, w: 0, h: 0); state.mask = nil; return }
        state.rect = r
        state.mask = c.allSatisfy { $0 >= 0.9999 } ? nil : c
    }
    func fill(_ p: Path, _ paint: Paint, evenOdd: Bool) {
        if case .color(let c) = paint, c.a <= 0 { return }
        guard let (r, c) = coverage(p, evenOdd) else { return }
        composite(r, c, paint)
    }
    private func composite(_ r: IRect, _ cov: [Float], _ paint: Paint) {
        let s = groups[groups.count - 1].surface, b = s.bounds
        let rr = r.intersect(b)
        if rr.w <= 0 || rr.h <= 0 { return }
        let inv = state.m.inverse
        for y in rr.y..<(rr.y + rr.h) {
            for x in rr.x..<(rr.x + rr.w) {
                let k = cov[(y - r.y) * r.w + x - r.x]
                if k <= 0 { continue }
                var col: RGBA
                switch paint {
                case .color(let c): col = c
                case .shader(let sh):
                    guard let inv else { continue }
                    let (u, v) = inv.apply(Double(x) + 0.5, Double(y) + 0.5)
                    col = sh.color(u, v)
                }
                let a = Float(col.a) * k, o = ((y - b.y) * b.w + x - b.x) * 4, q = 1 - a
                s.px[o] = Float(col.r) * a + s.px[o] * q
                s.px[o + 1] = Float(col.g) * a + s.px[o + 1] * q
                s.px[o + 2] = Float(col.b) * a + s.px[o + 2] * q
                s.px[o + 3] = a + s.px[o + 3] * q
            }
        }
    }
    func glyphs(_ r: GlyphRun) {
        for g in r.glyphs {
            fill(Path.glyph(r.font.outlines[g.id], scale: r.size / r.font.unitsPerEm, x: g.x, y: g.y), .color(r.color), evenOdd: false)
        }
    }
    func image(_ b: Bitmap, _ r: Rect) {
        guard let (rr, c) = coverage(.rect(r), false), let inv = state.m.inverse, b.width > 0, b.height > 0 else { return }
        let s = groups[groups.count - 1].surface, sb = s.bounds
        // Area average when shrinking, bilinear otherwise.
        let sx = Double(b.width) / r.w, sy = Double(b.height) / r.h
        let taps = max(1, min(8, Int((max(sx, sy) / state.m.scaleFactor).rounded(.up))))
        func px(_ x: Int, _ y: Int) -> (Double, Double, Double, Double) {
            let i = (max(0, min(b.height - 1, y)) * b.width + max(0, min(b.width - 1, x))) * 4
            let a = Double(b.px[i + 3]) / 255
            return (Double(b.px[i]) / 255 * a, Double(b.px[i + 1]) / 255 * a, Double(b.px[i + 2]) / 255 * a, a)
        }
        for y in rr.y..<(rr.y + rr.h) { for x in rr.x..<(rr.x + rr.w) {
            let k = Double(c[(y - rr.y) * rr.w + x - rr.x])
            if k <= 0 { continue }
            var t = (0.0, 0.0, 0.0, 0.0)
            for j in 0..<taps { for i in 0..<taps {
                let (u, v) = inv.apply(Double(x) + (Double(i) + 0.5) / Double(taps), Double(y) + (Double(j) + 0.5) / Double(taps))
                let fx = (u - r.x) * sx - 0.5, fy = (v - r.y) * sy - 0.5
                let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down)), ax = fx - Double(ix), ay = fy - Double(iy)
                for (qx, qy, w) in [(ix, iy, (1 - ax) * (1 - ay)), (ix + 1, iy, ax * (1 - ay)), (ix, iy + 1, (1 - ax) * ay), (ix + 1, iy + 1, ax * ay)] where w > 0 {
                    let p = px(qx, qy)
                    t.0 += p.0 * w; t.1 += p.1 * w; t.2 += p.2 * w; t.3 += p.3 * w
                }
            } }
            let n = k / Double(taps * taps), o = ((y - sb.y) * sb.w + x - sb.x) * 4, q = Float(1 - t.3 * n)
            s.px[o] = Float(t.0 * n) + s.px[o] * q; s.px[o + 1] = Float(t.1 * n) + s.px[o + 1] * q
            s.px[o + 2] = Float(t.2 * n) + s.px[o + 2] * q; s.px[o + 3] = Float(t.3 * n) + s.px[o + 3] * q
        } }
    }
    func blurred(_ p: Path, _ color: RGBA, sigma: Double, evenOdd: Bool) {
        if color.a <= 0 { return }
        let sg = sigma * state.m.scaleFactor
        if sg < 0.05 { fill(p, .color(color), evenOdd: evenOdd); return }
        let pad = Int((sg * 3).rounded(.up)) + 1
        let old = state
        state.mask = nil
        state.rect = IRect(x: old.rect.x - pad, y: old.rect.y - pad, w: old.rect.w + 2 * pad, h: old.rect.h + 2 * pad)
        // Rasterise with room for the blur to spread.
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        p.flatten(state.m) { a, b, c, d in x0 = min(x0, a, c); x1 = max(x1, a, c); y0 = min(y0, b, d); y1 = max(y1, b, d) }
        guard x0.isFinite else { state = old; return }
        let area = IRect.cover(Rect(x0 - Double(pad), y0 - Double(pad), x1 - x0 + 2 * Double(pad), y1 - y0 + 2 * Double(pad))).intersect(state.rect)
        guard area.w > 0, area.h > 0 else { state = old; return }
        var buf = CoverageBuffer(x0: area.x, y0: area.y, w: area.w, h: area.h)
        p.flatten(state.m) { buf.line($0, $1, $2, $3) }
        let c = Surface.blur(buf.coverage(evenOdd: evenOdd), area.w, area.h, 1, sg)
        state = old
        let r = area.intersect(old.rect)
        if r.w <= 0 || r.h <= 0 { return }
        var cut = [Float](repeating: 0, count: r.w * r.h)
        for y in 0..<r.h { for x in 0..<r.w { cut[y * r.w + x] = c[(y + r.y - area.y) * area.w + x + r.x - area.x] } }
        applyMask(&cut, r)
        composite(r, cut, .color(color))
    }
    func beginGroup(opacity: Double, blend: BlendMode, filters: [FilterOp], color: RGBA) {
        save()
        // The clip applies when the group is drawn back, unless a filter reaches outside.
        var pad = 0.0
        for f in filters { if case .blur(let s) = f { pad += s * 3 * state.m.scaleFactor }; if case .drop(let d) = f { pad += (d.blur * 1.5 + max(abs(d.x), abs(d.y))) * state.m.scaleFactor } }
        let p = Int(pad.rounded(.up)), r = state.rect
        let area = IRect(x: r.x - p, y: r.y - p, w: r.w + 2 * p, h: r.h + 2 * p)
        groups.append(Group(surface: Surface(area), opacity: opacity, blend: blend, filters: filters, scale: state.m.scaleFactor, color: color))
        state.rect = area; state.mask = nil
    }
    func endGroup() {
        let g = groups.removeLast()
        restore()
        let s = g.surface
        for f in g.filters { Filters.apply(f, s, g.scale, g.color) }
        let dst = groups[groups.count - 1].surface, r = s.bounds.intersect(state.rect).intersect(dst.bounds)
        if r.w <= 0 || r.h <= 0 { return }
        for y in r.y..<(r.y + r.h) { for x in r.x..<(r.x + r.w) {
            let i = ((y - s.bounds.y) * s.bounds.w + x - s.bounds.x) * 4
            var k = Float(g.opacity)
            if let m = state.mask { k *= m[(y - state.rect.y) * state.rect.w + x - state.rect.x] }
            let sa = s.px[i + 3] * k
            if sa <= 0 { continue }
            let o = ((y - dst.bounds.y) * dst.bounds.w + x - dst.bounds.x) * 4
            let ba = dst.px[o + 3]
            if g.blend == .normal {
                for c in 0..<4 { dst.px[o + c] = s.px[i + c] * k + dst.px[o + c] * (1 - sa) }
            } else {
                let ub: Blend.C = ba > 0 ? (dst.px[o] / ba, dst.px[o + 1] / ba, dst.px[o + 2] / ba) : (0, 0, 0)
                let a0 = s.px[i + 3]
                let us: Blend.C = (s.px[i] / a0, s.px[i + 1] / a0, s.px[i + 2] / a0)
                let m = Blend.mix(g.blend, ub, us)
                func c(_ s: Float, _ mm: Float, _ d: Float) -> Float { sa * (1 - ba) * s + sa * ba * mm + (1 - sa) * d }
                dst.px[o] = c(us.0, m.0, dst.px[o]); dst.px[o + 1] = c(us.1, m.1, dst.px[o + 1]); dst.px[o + 2] = c(us.2, m.2, dst.px[o + 2])
                dst.px[o + 3] = sa + ba * (1 - sa)
            }
        } }
    }
    func bitmap() -> Bitmap {
        let s = groups[0].surface
        var out = [UInt8](repeating: 0, count: s.px.count)
        for i in stride(from: 0, to: s.px.count, by: 4) {
            let a = s.px[i + 3]
            if a <= 0 { continue }
            for c in 0..<3 { out[i + c] = UInt8(max(0, min(255, (s.px[i + c] / a * 255).rounded()))) }
            out[i + 3] = UInt8(max(0, min(255, (a * 255).rounded())))
        }
        return Bitmap(width: s.bounds.w, height: s.bounds.h, px: out)
    }
}

enum Filters {
    /// A 4 by 5 colour matrix for the filter, or nil for blurs and shadows.
    static func matrix(_ f: FilterOp) -> [Double]? {
        func lumaMix(_ k: Double) -> [Double] {
            [0.2126 + 0.7874 * k, 0.7152 - 0.7152 * k, 0.0722 - 0.0722 * k, 0, 0, 0.2126 - 0.2126 * k, 0.7152 + 0.2848 * k, 0.0722 - 0.0722 * k, 0, 0,
                0.2126 - 0.2126 * k, 0.7152 - 0.7152 * k, 0.0722 + 0.9278 * k, 0, 0, 0, 0, 0, 1, 0]
        }
        func diag(_ k: Double, _ o: Double, _ a: Double = 1) -> [Double] { [k, 0, 0, 0, o, 0, k, 0, 0, o, 0, 0, k, 0, o, 0, 0, 0, a, 0] }
        switch f {
        case .brightness(let k): return diag(k, 0)
        case .contrast(let k): return diag(k, 0.5 - 0.5 * k)
        case .invert(let k): return diag(1 - 2 * k, k)
        case .opacity(let k): return diag(1, 0, k)
        case .grayscale(let k): return lumaMix(1 - k)
        case .saturate(let k): return lumaMix(k)
        case .sepia(let k):
            let q = 1 - k
            return [0.393 + 0.607 * q, 0.769 - 0.769 * q, 0.189 - 0.189 * q, 0, 0, 0.349 - 0.349 * q, 0.686 + 0.314 * q, 0.168 - 0.168 * q, 0, 0,
                0.272 - 0.272 * q, 0.534 - 0.534 * q, 0.131 + 0.869 * q, 0, 0, 0, 0, 0, 1, 0]
        case .hue(let d):
            let c = Trig.cos(d * .pi / 180), s = Trig.sin(d * .pi / 180)
            return [0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0,
                0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
                0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0, 0, 0, 0, 1, 0]
        case .blur, .drop: return nil
        }
    }
    static func apply(_ f: FilterOp, _ s: Surface, _ scale: Double, _ color: RGBA) {
        switch f {
        case .blur(let r): s.px = Surface.blur(s.px, s.bounds.w, s.bounds.h, 4, r * scale)
        case .drop(let d):
            let w = s.bounds.w, h = s.bounds.h
            var a = [Float](repeating: 0, count: w * h)
            let dx = Int((d.x * scale).rounded()), dy = Int((d.y * scale).rounded())
            for y in 0..<h { for x in 0..<w { let sx = x - dx, sy = y - dy; if sx >= 0, sy >= 0, sx < w, sy < h { a[y * w + x] = s.px[(sy * w + sx) * 4 + 3] } } }
            a = Surface.blur(a, w, h, 1, d.blur / 2 * scale)
            let c = d.color.get(color)
            for i in 0..<(w * h) {
                let sa = a[i] * Float(c.a), q = 1 - s.px[i * 4 + 3]
                s.px[i * 4] += Float(c.r) * sa * q; s.px[i * 4 + 1] += Float(c.g) * sa * q; s.px[i * 4 + 2] += Float(c.b) * sa * q; s.px[i * 4 + 3] += sa * q
            }
        default:
            guard let m = matrix(f) else { return }
            let k = m.map { Float($0) }
            for i in stride(from: 0, to: s.px.count, by: 4) {
                let a = s.px[i + 3]
                if a <= 0 { continue }
                let r = s.px[i] / a, g = s.px[i + 1] / a, b = s.px[i + 2] / a
                func row(_ o: Int) -> Float { max(0, min(1, k[o] * r + k[o + 1] * g + k[o + 2] * b + k[o + 3] * a + k[o + 4])) }
                let na = row(15)
                s.px[i] = row(0) * na; s.px[i + 1] = row(5) * na; s.px[i + 2] = row(10) * na; s.px[i + 3] = na
            }
        }
    }
}
