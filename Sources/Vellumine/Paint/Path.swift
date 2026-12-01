struct Matrix: Equatable, Sendable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
    static func translate(_ x: Double, _ y: Double) -> Matrix { Matrix(a: 1, b: 0, c: 0, d: 1, e: x, f: y) }
    static func scale(_ x: Double, _ y: Double) -> Matrix { Matrix(a: x, b: 0, c: 0, d: y, e: 0, f: 0) }
    /// The map that applies `o` first and then this one.
    func concat(_ o: Matrix) -> Matrix {
        Matrix(a: a * o.a + c * o.b, b: b * o.a + d * o.b, c: a * o.c + c * o.d, d: b * o.c + d * o.d, e: a * o.e + c * o.f + e, f: b * o.e + d * o.f + f)
    }
    func apply(_ x: Double, _ y: Double) -> (Double, Double) { (a * x + c * y + e, b * x + d * y + f) }
    var det: Double { a * d - b * c }
    var inverse: Matrix? {
        let k = det
        if abs(k) < 1e-12 { return nil }
        return Matrix(a: d / k, b: -b / k, c: -c / k, d: a / k, e: (c * f - d * e) / k, f: (b * e - a * f) / k)
    }
    var scaleFactor: Double { abs(det).squareRoot() }
    func bounds(_ r: Rect) -> Rect {
        let p = [apply(r.x, r.y), apply(r.right, r.y), apply(r.x, r.bottom), apply(r.right, r.bottom)]
        let x0 = p.map(\.0).min()!, y0 = p.map(\.1).min()!
        return Rect(x0, y0, p.map(\.0).max()! - x0, p.map(\.1).max()! - y0)
    }
}

struct Path: Sendable {
    enum Op: Sendable { case move(Double, Double), line(Double, Double), cubic(Double, Double, Double, Double, Double, Double), close }
    var ops: [Op] = []
    mutating func move(_ x: Double, _ y: Double) { ops.append(.move(x, y)) }
    mutating func line(_ x: Double, _ y: Double) { ops.append(.line(x, y)) }
    mutating func cubic(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ x: Double, _ y: Double) { ops.append(.cubic(a, b, c, d, x, y)) }
    mutating func close() { ops.append(.close) }

    static func rect(_ r: Rect) -> Path {
        var p = Path()
        p.move(r.x, r.y); p.line(r.right, r.y); p.line(r.right, r.bottom); p.line(r.x, r.bottom); p.close()
        return p
    }
    static func polygon(_ pts: [(Double, Double)]) -> Path {
        var p = Path()
        for (i, q) in pts.enumerated() { if i == 0 { p.move(q.0, q.1) } else { p.line(q.0, q.1) } }
        p.close()
        return p
    }
    static let k = 0.5522847498307936
    static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> Path {
        rounded(Rect(cx - rx, cy - ry, rx * 2, ry * 2), Radii(all: (rx, ry)))
    }
    /// Radii go top left, top right, bottom right, bottom left.
    static func rounded(_ r: Rect, _ q: Radii) -> Path {
        if q.isZero { return rect(r) }
        var p = Path()
        let (a, b, c, d) = (q.tl, q.tr, q.br, q.bl)
        p.move(r.x + a.0, r.y)
        p.line(r.right - b.0, r.y)
        p.cubic(r.right - b.0 * (1 - k), r.y, r.right, r.y + b.1 * (1 - k), r.right, r.y + b.1)
        p.line(r.right, r.bottom - c.1)
        p.cubic(r.right, r.bottom - c.1 * (1 - k), r.right - c.0 * (1 - k), r.bottom, r.right - c.0, r.bottom)
        p.line(r.x + d.0, r.bottom)
        p.cubic(r.x + d.0 * (1 - k), r.bottom, r.x, r.bottom - d.1 * (1 - k), r.x, r.bottom - d.1)
        p.line(r.x, r.y + a.1)
        p.cubic(r.x, r.y + a.1 * (1 - k), r.x + a.0 * (1 - k), r.y, r.x + a.0, r.y)
        p.close()
        return p
    }
    /// This path with another one cut out. The hole runs the other way round, so edges that coincide cancel exactly.
    func cutting(_ hole: Path) -> Path { adding(hole.reversed) }
    private var reversed: Path {
        var out = Path(), pts: [(Double, Double)] = [], segs: [Op] = []
        func flush() {
            guard let l = pts.last else { return }
            out.move(l.0, l.1)
            for i in segs.indices.reversed() {
                let t = pts[i]
                if case .cubic(let a, let b, let c, let d, _, _) = segs[i] { out.cubic(c, d, a, b, t.0, t.1) } else { out.line(t.0, t.1) }
            }
            out.close()
            pts = []; segs = []
        }
        for o in ops {
            switch o {
            case .move(let x, let y): flush(); pts = [(x, y)]
            case .line(let x, let y), .cubic(_, _, _, _, let x, let y): segs.append(o); pts.append((x, y))
            case .close: flush()
            }
        }
        flush()
        return out
    }
    func adding(_ other: Path) -> Path { var p = self; p.ops += other.ops; return p }
    /// Line segments in device space.
    func flatten(_ m: Matrix, _ emit: (Double, Double, Double, Double) -> Void) {
        var sx = 0.0, sy = 0.0, x = 0.0, y = 0.0, open = false
        for op in ops {
            switch op {
            case .move(let px, let py):
                if open { emit(x, y, sx, sy) }
                (x, y) = m.apply(px, py); sx = x; sy = y; open = true
            case .line(let px, let py):
                let (u, v) = m.apply(px, py)
                emit(x, y, u, v); x = u; y = v
            case .cubic(let a, let b, let c, let d, let e, let f):
                let (x1, y1) = m.apply(a, b), (x2, y2) = m.apply(c, d), (x3, y3) = m.apply(e, f)
                let dev = max(abs(x - 2 * x1 + x2) + abs(y - 2 * y1 + y2), abs(x1 - 2 * x2 + x3) + abs(y1 - 2 * y2 + y3))
                let n = max(1, min(200, Int((dev * 48).squareRoot().rounded(.up))))
                var px = x, py = y
                for i in 1...n {
                    let t = Double(i) / Double(n), s = 1 - t
                    let qx = s * s * s * x + 3 * s * s * t * x1 + 3 * s * t * t * x2 + t * t * t * x3
                    let qy = s * s * s * y + 3 * s * s * t * y1 + 3 * s * t * t * y2 + t * t * t * y3
                    emit(px, py, qx, qy); px = qx; py = qy
                }
                x = x3; y = y3
            case .close: emit(x, y, sx, sy); x = sx; y = sy; open = false
            }
        }
        if open { emit(x, y, sx, sy) }
    }
    static func glyph(_ o: Outline, scale: Double, x: Double, y: Double) -> Path {
        var p = Path(), cx = 0.0, cy = 0.0
        func t(_ a: Double, _ b: Double) -> (Double, Double) { (x + a * scale, y - b * scale) }
        for op in o.ops {
            switch op {
            case .move(let a, let b): let q = t(a, b); p.move(q.0, q.1); (cx, cy) = q
            case .line(let a, let b): let q = t(a, b); p.line(q.0, q.1); (cx, cy) = q
            case .quad(let a, let b, let c, let d):
                let q = t(a, b), r = t(c, d)
                p.cubic(cx + (q.0 - cx) * 2 / 3, cy + (q.1 - cy) * 2 / 3, r.0 + (q.0 - r.0) * 2 / 3, r.1 + (q.1 - r.1) * 2 / 3, r.0, r.1)
                (cx, cy) = r
            case .close: p.close()
            }
        }
        return p
    }
}
struct Radii: Equatable, Sendable {
    var tl = (0.0, 0.0), tr = (0.0, 0.0), br = (0.0, 0.0), bl = (0.0, 0.0)
    init() {}
    init(all: (Double, Double)) { tl = all; tr = all; br = all; bl = all }
    var isZero: Bool { tl.0 * tl.1 == 0 && tr.0 * tr.1 == 0 && br.0 * br.1 == 0 && bl.0 * bl.1 == 0 }
    static func == (a: Radii, b: Radii) -> Bool { a.tl == b.tl && a.tr == b.tr && a.br == b.br && a.bl == b.bl }
    func inset(_ t: Double, _ r: Double, _ b: Double, _ l: Double) -> Radii {
        var q = self
        func s(_ p: (Double, Double), _ x: Double, _ y: Double) -> (Double, Double) { (max(0, p.0 - x), max(0, p.1 - y)) }
        q.tl = s(tl, l, t); q.tr = s(tr, r, t); q.br = s(br, r, b); q.bl = s(bl, l, b)
        return q
    }
}
