/// Backgrounds, gradients and borders.
extension Painter {
    func background(_ b: Box, border: Rect, padding: Rect, content: Rect, radii q: Radii, positioning: Rect?) {
        let s = b.style, n = s.bgImage.count
        func pick<T>(_ a: [T], _ i: Int) -> T { a[i % a.count] }
        func area(_ k: BoxArea) -> (Rect, Radii) {
            switch k {
            case .border, .text: return (border, q)
            case .padding: return (padding, q.inset(padding.y - border.y, border.right - padding.right, border.bottom - padding.bottom, padding.x - border.x))
            case .content: return (content, q.inset(content.y - border.y, border.right - content.right, border.bottom - content.bottom, content.x - border.x))
            }
        }
        func clipTo(_ k: BoxArea) {
            if k == .text { c.clip(textPath(b), evenOdd: false); return }
            let (r, z) = area(k)
            c.clip(.rounded(r, z), evenOdd: false)
        }
        let col = s.bgColor.get(s.inh.color)
        if col.a > 0 {
            let k = pick(s.bgClip, n - 1)
            if k == .text { c.save(); clipTo(k); c.fill(.rect(border), .color(col), evenOdd: false); c.restore() } else { let (r, z) = area(k); c.fill(.rounded(r, z), .color(col), evenOdd: false) }
        }
        for i in (0..<n).reversed() {
            let img = s.bgImage[i]
            if img == .none { continue }
            let origin = positioning ?? (pick(s.bgFixed, i) ? Rect(0, 0, l.viewport.width, l.viewport.height) : area(pick(s.bgOrigin, i)).0)
            var bmp: Bitmap?
            if case .url(let u) = img { bmp = images(u); if bmp == nil { continue } }
            var tw: Double, th: Double
            let nat = bmp.map { (Double($0.width), Double($0.height)) }
            switch pick(s.bgSize, i) {
            case .cover: let m = nat ?? (origin.w, origin.h); let k = max(origin.w / m.0, origin.h / m.1); tw = m.0 * k; th = m.1 * k
            case .contain: let m = nat ?? (origin.w, origin.h); let k = min(origin.w / m.0, origin.h / m.1); tw = m.0 * k; th = m.1 * k
            case .size(let a, let z):
                let x = a.resolve(origin.w), y = z.resolve(origin.h)
                if let m = nat {
                    tw = x ?? y.map { $0 * m.0 / m.1 } ?? m.0; th = y ?? x.map { $0 * m.1 / m.0 } ?? m.1
                } else { tw = x ?? origin.w; th = y ?? origin.h }
            }
            if tw < 0.01 || th < 0.01 { continue }
            let rep = pick(s.bgRepeat, i)
            if rep[0] == .round { tw = origin.w / max(1, (origin.w / tw).rounded()) }
            if rep[1] == .round { th = origin.h / max(1, (origin.h / th).rounded()) }
            func place(_ l: Len, _ full: Double, _ t: Double) -> Double {
                switch l { case .pct(let p): return (full - t) * p / 100; case .calc(let x, let p): return x + (full - t) * p / 100; default: return l.get(full - t) }
            }
            var x = origin.x + place(pick(s.bgPosX, i), origin.w, tw), y = origin.y + place(pick(s.bgPosY, i), origin.h, th)
            var stepX = tw, stepY = th
            if rep[0] == .space { let k = (origin.w / tw).rounded(.down); if k > 1 { stepX = tw + (origin.w - k * tw) / (k - 1); x = origin.x } }
            if rep[1] == .space { let k = (origin.h / th).rounded(.down); if k > 1 { stepY = th + (origin.h - k * th) / (k - 1); y = origin.y } }
            let clipK = pick(s.bgClip, i), vis = positioning ?? area(clipK).0
            let repX = rep[0] != .noRepeat, repY = rep[1] != .noRepeat
            if repX { x -= ((x - vis.x) / stepX).rounded(.up) * stepX }
            if repY { y -= ((y - vis.y) / stepY).rounded(.up) * stepY }
            let blend = pick(s.bgBlend, i)
            c.save()
            if blend != .normal { c.beginGroup(opacity: 1, blend: blend, filters: [], color: .black) }
            if positioning == nil { clipTo(clipK) }
            var tiles = 0, ty = y
            repeat {
                var tx = x
                repeat {
                    let r = Rect(tx, ty, tw, th)
                    if let bmp { c.image(bmp, r) } else if case .gradient(let g, let rp) = img { c.fill(.rect(r), .shader(shader(g, rp, r, s.inh.color)), evenOdd: false) }
                    tx += stepX; tiles += 1
                } while repX && tx < vis.right && tiles < 60000
                ty += stepY
            } while repY && ty < vis.bottom && tiles < 60000
            if blend != .normal { c.endGroup() }
            c.restore()
        }
    }
    func shader(_ g: Gradient, _ repeating: Bool, _ r: Rect, _ cur: RGBA) -> Shader {
        switch g {
        case .linear(let angle, let corner, let stops):
            var dx: Double, dy: Double
            if let a = angle { dx = Trig.sin(a * .pi / 180); dy = -Trig.cos(a * .pi / 180) } else {
                // The 50% line joins the two neighbouring corners.
                dx = Double(corner!.0) * r.h; dy = Double(corner!.1) * r.w
                let k = (dx * dx + dy * dy).squareRoot()
                if k > 0 { dx /= k; dy /= k }
            }
            let len = abs(r.w * dx) + abs(r.h * dy), cx = r.x + r.w / 2, cy = r.y + r.h / 2
            return Shader(kind: .linear(cx - dx * len / 2, cy - dy * len / 2, cx + dx * len / 2, cy + dy * len / 2), stops: fix(stops, len, cur), repeating: repeating)
        case .radial(let circle, let extent, let size, let at, let stops):
            let cx = r.x + at.0.get(r.w), cy = r.y + at.1.get(r.h)
            var rx: Double, ry: Double
            let l = abs(cx - r.x), ri = abs(r.right - cx), t = abs(cy - r.y), b = abs(r.bottom - cy)
            if let s = size { rx = s.0.get(r.w); ry = s.1.get(r.h) } else if circle {
                let k: Double
                switch extent {
                case "closest-side": k = min(l, ri, t, b)
                case "farthest-side": k = max(l, ri, t, b)
                case "closest-corner": let x = min(l, ri), y = min(t, b); k = (x * x + y * y).squareRoot()
                default: let x = max(l, ri), y = max(t, b); k = (x * x + y * y).squareRoot()
                }
                rx = k; ry = k
            } else {
                switch extent {
                case "closest-side": rx = min(l, ri); ry = min(t, b)
                case "farthest-side": rx = max(l, ri); ry = max(t, b)
                case "closest-corner": rx = min(l, ri) * 2.0.squareRoot(); ry = min(t, b) * 2.0.squareRoot()
                default: rx = max(l, ri) * 2.0.squareRoot(); ry = max(t, b) * 2.0.squareRoot()
                }
            }
            return Shader(kind: .radial(cx, cy, max(rx, 0.001), max(ry, 0.001)), stops: fix(stops, rx, cur), repeating: repeating)
        case .conic(let from, let at, let stops):
            return Shader(kind: .conic(r.x + at.0.get(r.w), r.y + at.1.get(r.h), from), stops: fix(stops, 1, cur), repeating: repeating)
        }
    }
    /// Resolves stop positions to fractions of the gradient length.
    private func fix(_ stops: [ColorStop], _ len: Double, _ cur: RGBA) -> [(Double, RGBA)] {
        var out: [(Double?, RGBA, Bool)] = stops.map { s in
            var p: Double?
            if let l = s.pos { if case .pct(let x) = l { p = x / 100 } else if len > 0 { p = l.get(len) / len } else { p = 0 } }
            return (p, s.color.get(cur), s.hint)
        }
        if out[0].0 == nil { out[0].0 = 0 }
        if out[out.count - 1].0 == nil { out[out.count - 1].0 = 1 }
        var last = 0.0
        for i in out.indices { if let p = out[i].0 { last = max(last, p); out[i].0 = last } }
        var i = 1
        while i < out.count {
            if out[i].0 == nil {
                var j = i
                while out[j].0 == nil { j += 1 }
                let a = out[i - 1].0!, z = out[j].0!
                for k in i..<j { out[k].0 = a + (z - a) * Double(k - i + 1) / Double(j - i + 1) }
                i = j
            }
            i += 1
        }
        // A hint becomes a run of stops along its curve.
        var res: [(Double, RGBA)] = []
        for k in out.indices {
            if !out[k].2 { res.append((out[k].0!, out[k].1)); continue }
            let a = out[k - 1], z = out[k + 1], h = out[k].0!
            let span = z.0! - a.0!
            if span <= 0 { continue }
            let m = max(0.0001, min(0.9999, (h - a.0!) / span)), e = Trig.log(0.5) / Trig.log(m)
            for q in 1..<16 {
                let t = Double(q) / 16, w = Trig.pow(t, e)
                res.append((a.0! + span * t, RGBA(a.1.r + (z.1.r - a.1.r) * w, a.1.g + (z.1.g - a.1.g) * w, a.1.b + (z.1.b - a.1.b) * w, a.1.a + (z.1.a - a.1.a) * w)))
            }
        }
        return res
    }

    // MARK: Borders

    func rule(_ r: Rect, _ style: BorderStyle, _ col: RGBA, horizontal: Bool) {
        let w = horizontal ? r.h : r.w, len = horizontal ? r.w : r.h
        if w <= 0 || len <= 0 { return }
        switch style {
        case .none, .hidden: return
        case .dotted, .dashed:
            let dash = style == .dotted ? w : w * 2.5
            let n = max(1, ((len + dash) / (dash * 2)).rounded())
            let gap = n > 1 ? (len - n * dash) / (n - 1) : 0
            var p = Path()
            for i in 0..<Int(n) {
                let o = Double(i) * (dash + gap)
                if style == .dotted { p = p.adding(horizontal ? .ellipse(r.x + o + w / 2, r.y + w / 2, w / 2, w / 2) : .ellipse(r.x + w / 2, r.y + o + w / 2, w / 2, w / 2)) } else { p = p.adding(.rect(horizontal ? Rect(r.x + o, r.y, dash, w) : Rect(r.x, r.y + o, w, dash))) }
            }
            c.fill(p, .color(col), evenOdd: false)
        case .double where w >= 3:
            let t = w / 3
            if horizontal {
                c.fill(Path.rect(Rect(r.x, r.y, r.w, t)).adding(.rect(Rect(r.x, r.bottom - t, r.w, t))), .color(col), evenOdd: false)
            } else { c.fill(Path.rect(Rect(r.x, r.y, t, r.h)).adding(.rect(Rect(r.right - t, r.y, t, r.h))), .color(col), evenOdd: false) }
        default: c.fill(.rect(r), .color(col), evenOdd: false)
        }
    }
    private func shade(_ col: RGBA, dark: Bool) -> RGBA {
        if !dark { return col }
        return RGBA(col.r * 0.62, col.g * 0.62, col.b * 0.62, col.a)
    }
    func borders(_ b: Box, _ r: Rect, _ q: Radii, _ w: (Double, Double, Double, Double)) {
        let s = b.style, cur = s.inh.color
        if w.0 + w.1 + w.2 + w.3 <= 0 { return }
        let styles = [s.bsT, s.bsR, s.bsB, s.bsL], cols = [s.bcT.get(cur), s.bcR.get(cur), s.bcB.get(cur), s.bcL.get(cur)], ws = [w.0, w.1, w.2, w.3]
        func ring(_ a: Double, _ z: Double) -> Path {
            let o = r.inset(w.0 * a, w.1 * a, w.2 * a, w.3 * a), i = r.inset(w.0 * z, w.1 * z, w.2 * z, w.3 * z)
            return Path.rounded(o, q.inset(w.0 * a, w.1 * a, w.2 * a, w.3 * a)).cutting(.rounded(i, q.inset(w.0 * z, w.1 * z, w.2 * z, w.3 * z)))
        }
        let live = (0..<4).filter { ws[$0] > 0 }
        let same = live.allSatisfy { styles[$0] == styles[live[0]] && cols[$0] == cols[live[0]] }
        if same, styles[live[0]] == .solid || styles[live[0]] == .double && ws.max()! < 3 { c.fill(ring(0, 1), .color(cols[live[0]]), evenOdd: true); return }
        if same, styles[live[0]] == .double {
            c.fill(ring(0, 1.0 / 3), .color(cols[live[0]]), evenOdd: true); c.fill(ring(2.0 / 3, 1), .color(cols[live[0]]), evenOdd: true); return
        }
        let i = r.inset(w.0, w.1, w.2, w.3)
        // The sides meet on the lines from the outer to the inner corners.
        let quads: [[(Double, Double)]] = [
            [(r.x, r.y), (r.right, r.y), (i.right, i.y), (i.x, i.y)], [(r.right, r.y), (r.right, r.bottom), (i.right, i.bottom), (i.right, i.y)],
            [(r.right, r.bottom), (r.x, r.bottom), (i.x, i.bottom), (i.right, i.bottom)], [(r.x, r.bottom), (r.x, r.y), (i.x, i.y), (i.x, i.bottom)],
        ]
        for k in live {
            let dark = k == 0 || k == 3
            if q.isZero, live.count == 1 || styles[k] == .dotted || styles[k] == .dashed {
                let side = [Rect(r.x, r.y, r.w, w.0), Rect(r.right - w.1, r.y, w.1, r.h), Rect(r.x, r.bottom - w.2, r.w, w.2), Rect(r.x, r.y, w.3, r.h)][k]
                if ![.groove, .ridge, .inset, .outset].contains(styles[k]) { rule(side, styles[k], cols[k], horizontal: k == 0 || k == 2); continue }
            }
            c.save()
            if q.isZero { c.clip(.polygon(quads[k]), evenOdd: false) } else {
                // With curves the wedge reaches to the middle of the box.
                let cx = r.x + r.w / 2, cy = r.y + r.h / 2
                var pts = [quads[k][0], quads[k][1]]
                let t = min(r.w, r.h) / 2
                func toward(_ p: (Double, Double), _ e: (Double, Double)) -> (Double, Double) {
                    let dx = e.0 - p.0, dy = e.1 - p.1
                    if abs(dx) < 1e-9 || abs(dy) < 1e-9 { return (cx, cy) }
                    let m = min(t / abs(dx), t / abs(dy))
                    return (p.0 + dx * m, p.1 + dy * m)
                }
                pts.append(toward(quads[k][1], quads[k][2])); pts.append(toward(quads[k][0], quads[k][3]))
                c.clip(.polygon(pts), evenOdd: false)
            }
            switch styles[k] {
            case .double: c.fill(ring(0, 1.0 / 3), .color(cols[k]), evenOdd: true); c.fill(ring(2.0 / 3, 1), .color(cols[k]), evenOdd: true)
            case .inset: c.fill(ring(0, 1), .color(shade(cols[k], dark: dark)), evenOdd: true)
            case .outset: c.fill(ring(0, 1), .color(shade(cols[k], dark: !dark)), evenOdd: true)
            case .groove: c.fill(ring(0, 0.5), .color(shade(cols[k], dark: dark)), evenOdd: true); c.fill(ring(0.5, 1), .color(shade(cols[k], dark: !dark)), evenOdd: true)
            case .ridge: c.fill(ring(0, 0.5), .color(shade(cols[k], dark: !dark)), evenOdd: true); c.fill(ring(0.5, 1), .color(shade(cols[k], dark: dark)), evenOdd: true)
            default: c.fill(ring(0, 1), .color(cols[k]), evenOdd: true)
            }
            c.restore()
        }
    }
}
