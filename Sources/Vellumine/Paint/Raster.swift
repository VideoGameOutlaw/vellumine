/// Exact area coverage: each edge adds its signed area to a buffer that holds, per pixel, the change of
/// coverage along the row. A running sum gives the coverage without sampling.
struct CoverageBuffer {
    let x0: Int, y0: Int, w: Int, h: Int
    var acc: [Float]

    init(x0: Int, y0: Int, w: Int, h: Int) {
        self.x0 = x0; self.y0 = y0; self.w = w; self.h = h
        acc = [Float](repeating: 0, count: (w + 2) * h)
    }
    mutating func line(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) {
        if ay == by { return }
        var (x0, y0, x1, y1) = (ax - Double(self.x0), ay - Double(self.y0), bx - Double(self.x0), by - Double(self.y0))
        var dir: Double = 1
        if y0 > y1 { swap(&x0, &x1); swap(&y0, &y1); dir = -1 }
        if y1 <= 0 || y0 >= Double(h) { return }
        let dxdy = (x1 - x0) / (y1 - y0)
        if y0 < 0 { x0 -= y0 * dxdy; y0 = 0 }
        if y1 > Double(h) { y1 = Double(h) }
        var x = x0, y = y0
        var row = Int(y0)
        let w = self.w, h = self.h, stride = w + 2, W = Double(w)
        acc.withUnsafeMutableBufferPointer { acc in
            while row < h && y < y1 {
                let ny = min(Double(row + 1), y1), dy = ny - y
                let nx = x + dxdy * dy
                let d = dir * dy
                var l = min(x, nx), r = max(x, nx)
                let base = row * stride
                // Parts outside are projected on the border, so nothing leaks past the clip.
                if r <= 0 { acc[base] += Float(d) } else if l >= W { } else if l < 0 || r > W {
                    let full = r - l
                    if l < 0 { let f = full > 0 ? -l / full : 0; acc[base] += Float(d * f); Self.segment(acc, base, w, 0, min(r, W), d * (min(r, W) / full)) } else { Self.segment(acc, base, w, l, W, d * (W - l) / full) }
                    l = 0; r = 0
                } else { Self.segment(acc, base, w, l, r, d) }
                x = nx; y = ny; row += 1
            }
        }
    }
    /// Adds one edge piece within a row whose x range lies inside the buffer.
    @inline(__always) private static func segment(_ acc: UnsafeMutableBufferPointer<Float>, _ base: Int, _ w: Int, _ l: Double, _ r: Double, _ d: Double) {
        let li = min(Int(l), w), ri = min(Int(r.rounded(.up)), w + 1)
        if ri <= li + 1 {
            let mid = (l + r) / 2 - Double(li)
            acc[base + li] += Float(d * (1 - mid)); acc[base + li + 1] += Float(d * mid)
            return
        }
        let s = 1 / (r - l)
        let x0f = l - Double(li), a0 = 0.5 * s * (1 - x0f) * (1 - x0f)
        let x1f = r - Double(ri) + 1, am = 0.5 * s * x1f * x1f
        acc[base + li] += Float(d * a0)
        if ri == li + 2 { acc[base + li + 1] += Float(d * (1 - a0 - am)) } else {
            let a1 = s * (1.5 - x0f)
            acc[base + li + 1] += Float(d * (a1 - a0))
            if ri - 1 > li + 2 { for k in (li + 2)..<(ri - 1) { acc[base + k] += Float(d * s) } }
            let a2 = a1 + Double(ri - li - 3) * s
            acc[base + ri - 1] += Float(d * (1 - a2 - am))
        }
        acc[base + ri] += Float(d * am)
    }
    /// Coverage per pixel, row by row.
    func coverage(evenOdd: Bool) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            var s: Float = 0
            let b = y * (w + 2)
            for x in 0..<w {
                s += acc[b + x]
                if evenOdd {
                    let m = abs(s).truncatingRemainder(dividingBy: 2)
                    out[y * w + x] = m > 1 ? 2 - m : m
                } else { out[y * w + x] = min(1, abs(s)) }
            }
        }
        return out
    }
}

struct IRect: Equatable {
    var x: Int, y: Int, w: Int, h: Int
    func intersect(_ o: IRect) -> IRect {
        let l = max(x, o.x), t = max(y, o.y)
        return IRect(x: l, y: t, w: max(0, min(x + w, o.x + o.w) - l), h: max(0, min(y + h, o.y + o.h) - t))
    }
    static func cover(_ r: Rect) -> IRect {
        func c(_ v: Double) -> Double { max(-1e7, min(1e7, v)) }
        let l = Int(c(r.x).rounded(.down)), t = Int(c(r.y).rounded(.down))
        return IRect(x: l, y: t, w: Int(c(r.right).rounded(.up)) - l, h: Int(c(r.bottom).rounded(.up)) - t)
    }
}

/// Premultiplied RGBA in 32 bit floats, in sRGB as browsers blend.
final class Surface {
    let bounds: IRect
    var px: [Float]
    init(_ b: IRect) { bounds = b; px = [Float](repeating: 0, count: max(0, b.w * b.h * 4)) }

    /// Gaussian blur, separable, with the exact kernel.
    static func blur(_ a: [Float], _ w: Int, _ h: Int, _ channels: Int, _ sigma: Double) -> [Float] {
        if sigma <= 0.01 || w == 0 || h == 0 { return a }
        let r = Int((sigma * 3).rounded(.up))
        var k = (-r...r).map { Float(Trig.exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let s = k.reduce(0, +)
        k = k.map { $0 / s }
        var t = [Float](repeating: 0, count: a.count), o = t
        for y in 0..<h { for x in 0..<w { for c in 0..<channels {
            var v: Float = 0
            let lo = max(-r, -x), hi = min(r, w - 1 - x)
            if lo <= hi { for i in lo...hi { v += k[i + r] * a[(y * w + x + i) * channels + c] } }
            t[(y * w + x) * channels + c] = v
        } } }
        for y in 0..<h { let lo = max(-r, -y), hi = min(r, h - 1 - y); if lo > hi { continue }
            for i in lo...hi { let kk = k[i + r], src = (y + i) * w * channels, dst = y * w * channels
                for n in 0..<(w * channels) { o[dst + n] += kk * t[src + n] } } }
        return o
    }
}

enum Blend {
    static func separable(_ m: BlendMode, _ b: Float, _ s: Float) -> Float {
        switch m {
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .overlay: return separable(.hardLight, s, b)
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .colorDodge: return b == 0 ? 0 : s >= 1 ? 1 : min(1, b / (1 - s))
        case .colorBurn: return b >= 1 ? 1 : s <= 0 ? 0 : 1 - min(1, (1 - b) / s)
        case .hardLight: return s <= 0.5 ? b * 2 * s : b + (2 * s - 1) - b * (2 * s - 1)
        case .softLight:
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (d - b)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        default: return s
        }
    }
    typealias C = (Float, Float, Float)
    static func lum(_ c: C) -> Float { 0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2 }
    static func setLum(_ c: C, _ l: Float) -> C {
        let d = l - lum(c)
        let n: C = (c.0 + d, c.1 + d, c.2 + d)
        let L = lum(n), mn = min(n.0, n.1, n.2), mx = max(n.0, n.1, n.2)
        func f(_ v: Float) -> Float {
            var v = v
            if mn < 0 { v = L + (v - L) * L / (L - mn) }
            if mx > 1 { v = L + (v - L) * (1 - L) / (mx - L) }
            return v
        }
        return (f(n.0), f(n.1), f(n.2))
    }
    static func sat(_ c: C) -> Float { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
    static func setSat(_ c: C, _ s: Float) -> C {
        let mn = min(c.0, c.1, c.2), mx = max(c.0, c.1, c.2)
        if mx <= mn { return (0, 0, 0) }
        func f(_ v: Float) -> Float { (v - mn) * s / (mx - mn) }
        return (f(c.0), f(c.1), f(c.2))
    }
    static func mix(_ m: BlendMode, _ b: C, _ s: C) -> C {
        switch m {
        case .normal: return s
        case .hue: return setLum(setSat(s, sat(b)), lum(b))
        case .saturation: return setLum(setSat(b, sat(s)), lum(b))
        case .color: return setLum(s, lum(b))
        case .luminosity: return setLum(b, lum(s))
        default: return (separable(m, b.0, s.0), separable(m, b.1, s.1), separable(m, b.2, s.2))
        }
    }
}
