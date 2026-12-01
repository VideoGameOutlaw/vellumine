/// Paints a laid out tree in the order of CSS 2.1 appendix E.
final class Painter {
    let l: Layouter
    let c: Canvas
    /// Elements whose background went to the canvas.
    private var propagated: Box?

    let images: (String) -> Bitmap?
    init(_ l: Layouter, _ c: Canvas, images: @escaping (String) -> Bitmap?) { self.l = l; self.c = c; self.images = images }

    func paint(_ root: Box, area: Rect) {
        canvasBackground(root, area)
        stacking(root)
    }
    /// Paints one box on its own, with everything in it.
    func paintAlone(_ b: Box) { stacking(b) }
    func canvasBackground(_ root: Box, _ area: Rect) {
        guard let html = root.children.first(where: { $0.node != nil }) else { return }
        func visible(_ b: Box) -> Bool { b.style.bgColor.get(b.style.inh.color).a > 0 || b.style.bgImage.contains { $0 != .none } }
        var src: Box? = visible(html) ? html : nil
        if src == nil { src = html.children.first { $0.node?.name == "body" && visible($0) } }
        guard let s = src else { return }
        propagated = s
        let full = area.union(html.borderRect)
        background(s, border: full, padding: full, content: full, radii: Radii(), positioning: full)
    }

    // MARK: Stacking

    private func isPositioned(_ b: Box) -> Bool { b.kind != .text && b.style.position != .static }
    /// Boxes that are lifted out of the normal phases.
    private func lifted(_ b: Box) -> Bool {
        if b.kind == .text || b.kind == .br { return false }
        if isPositioned(b) || b.style.stacks { return true }
        if let p = b.parent, p.style.display.inner == .flex || p.style.display.inner == .grid, b.style.z != nil { return true }
        return false
    }
    private func zIndex(_ b: Box) -> Int? {
        if isPositioned(b) { return b.style.z }
        if let p = b.parent, p.style.display.inner == .flex || p.style.display.inner == .grid { return b.style.z }
        return nil
    }
    private func collect(_ b: Box, _ out: inout [Box]) {
        for k in b.children {
            if lifted(k) {
                out.append(k)
                if !(k.style.stacks || zIndex(k) != nil) { collect(k, &out) }
            } else { collect(k, &out) }
        }
    }
    /// Paints a box that establishes a stacking context.
    private func stacking(_ b: Box) {
        guard effects(b) else { return }
        var kids: [Box] = []
        collect(b, &kids)
        let order = kids.enumerated().sorted { a, z in
            let x = zIndex(a.element) ?? 0, y = zIndex(z.element) ?? 0
            return x != y ? x < y : a.offset < z.offset
        }.map(\.element)
        if b.kind != .inline { decorations(b) }
        contentClip(b) {
            for k in order where (zIndex(k) ?? 0) < 0 { deferred(k, b) }
            phases(b)
            for k in order where (zIndex(k) ?? 0) >= 0 { deferred(k, b) }
        }
        outline(b)
        endEffects(b)
    }
    /// Paints a lifted descendant inside the clips between it and its stacking context.
    private func deferred(_ k: Box, _ root: Box) {
        var chain: [Box] = [], q = k.offsetParent
        while let x = q, x !== root { chain.append(x); q = x.offsetParent }
        func go(_ i: Int) {
            if i < 0 {
                if k.style.stacks || zIndex(k) != nil { stacking(k) } else { pseudo(k) }
                return
            }
            contentClip(chain[i]) { go(i - 1) }
        }
        go(chain.count - 1)
    }
    /// Like a stacking context, but positioned descendants belong to the parent context.
    private func pseudo(_ b: Box) {
        if b.kind == .inline { inlineBox(b); return }
        decorations(b)
        contentClip(b) { phases(b) }
        outline(b)
    }
    private func phases(_ b: Box) {
        if b.kind == .inline { inlineBox(b); return }
        if b.kind == .replaced { return }
        blocks(b); floats(b); inlines(b)
    }
    /// Runs `body` inside the overflow clip, the columns or the vertical mapping of a box.
    private func contentClip(_ b: Box, _ body: () -> Void) {
        if b.kind != .block || b === l.icb { body(); return }
        if let f = b.flow, !f.isPage {
            let n = max(1, Int((b.flowLength / f.height - 0.001).rounded(.up)))
            for k in 0..<min(n, 1000) {
                c.save()
                let x = b.absX + Double(k) * (f.width + f.gap)
                c.clip(.rect(Rect(x - (n > 1 ? f.gap / 2 : 1e4), b.absY + (k == 0 ? -1e4 : 0.6), f.width + (n > 1 ? f.gap : 2e4), f.height + (k == 0 ? 1e4 : -0.6) + (k == n - 1 ? 1e4 : 0))), evenOdd: false)
                c.concat(.translate(Double(k) * (f.width + f.gap), -Double(k) * f.height))
                body()
                c.restore()
            }
            columnRules(b, f, n)
            return
        }
        if b.vertical != nil {
            let r = b.contentRect
            c.save()
            if b.style.inh.writingMode == .verticalRL { c.concat(Matrix(a: 0, b: 1, c: -1, d: 0, e: r.right + r.y, f: r.y - r.x)) } else { c.concat(Matrix(a: 0, b: 1, c: 1, d: 0, e: r.x - r.y, f: r.y - r.x)) }
            body()
            c.restore()
            return
        }
        if b.style.overflowX != .visible || b.style.overflowY != .visible, !(b.style.display.inner == .table) {
            c.save()
            c.clip(.rounded(b.paddingRect, radii(b, b.borderRect).inset(b.bT, b.bR, b.bB, b.bL)), evenOdd: false)
            body()
            c.restore()
            return
        }
        body()
    }
    private func columnRules(_ b: Box, _ f: FlowInfo, _ n: Int) {
        guard let p = b.parent, p.style.colRuleS != .none, p.style.colRuleW > 0, n > 1 else { return }
        let s = p.style, w = s.colRuleW
        for k in 1..<min(n, f.count) {
            let x = b.absX + Double(k) * (f.width + f.gap) - f.gap / 2
            rule(Rect(x - w / 2, b.absY, w, b.h), s.colRuleS, s.colRuleC.get(s.inh.color), horizontal: false)
        }
    }

    // MARK: Phases

    private func blocks(_ b: Box) {
        for k in b.children where !k.isInlineLevel && !k.isFloat && !lifted(k) {
            if atomicItem(k) { pseudo(k); continue }
            decorations(k)
            contentClip(k) { blocks(k) }
        }
    }
    private func atomicItem(_ k: Box) -> Bool { k.parent.map { $0.style.display.inner == .flex || $0.style.display.inner == .grid } ?? false }
    private func floats(_ b: Box) {
        for k in b.children where !lifted(k) {
            if k.isFloat { pseudo(k) } else if k.kind == .inline { floats(k) } else if !k.isInlineLevel, !atomicItem(k) { contentClip(k) { floats(k) } }
        }
    }
    private func inlines(_ b: Box) {
        if !b.lines.isEmpty { lines(b) }
        marker(b)
        for k in b.children where !k.isInlineLevel && !k.isFloat && !lifted(k) && !atomicItem(k) {
            contentClip(k) { inlines(k) }
        }
    }
    private func liftedInline(_ x: Box, under b: Box) -> Bool {
        var q: Box? = x
        while let k = q, k !== b { if k.kind == .inline, lifted(k) { return true }; q = k.parent }
        return false
    }
    private func lines(_ b: Box) {
        for ln in b.lines {
            for f in ln.frags { if case .box = f.kind, !liftedInline(f.box, under: b) { inlineDecoration(f, b) } }
            for f in ln.frags {
                switch f.kind {
                case .text: if !liftedInline(f.box.parent!, under: b) { text(f, b) }
                case .atomic: if !lifted(f.box), !liftedInline(f.box.parent!, under: b) { pseudo(f.box) }
                case .box: break
                }
            }
        }
    }
    /// A positioned or stacking inline box: its fragments and what is in them.
    private func inlineBox(_ x: Box) {
        guard let b = x.offsetParent else { return }
        func inside(_ k: Box) -> Bool {
            var q: Box? = k
            while let z = q, z !== b { if z === x { return true }; if z.kind == .inline, lifted(z) { return false }; q = z.parent }
            return false
        }
        c.save()
        var dx = 0.0, dy = 0.0, q: Box? = x
        while let z = q, z.kind == .inline { dx += z.relX; dy += z.relY; q = z.parent }
        c.concat(.translate(dx, dy))
        for ln in b.lines {
            for f in ln.frags { if case .box = f.kind, inside(f.box) { inlineDecoration(f, b) } }
            for f in ln.frags {
                switch f.kind {
                case .text: if inside(f.box.parent!) { text(f, b) }
                case .atomic:
                    // Atomic boxes already include the relative offset in their position.
                    if !lifted(f.box), inside(f.box.parent!) { c.save(); c.concat(.translate(-dx, -dy)); pseudo(f.box); c.restore() }
                case .box: break
                }
            }
        }
        c.restore()
    }

    // MARK: Effects

    private func matrix(_ b: Box) -> Matrix {
        let r = b.kind == .inline ? Rect(b.absX, b.absY, 0, 0) : b.borderRect, s = b.style
        let ox = r.x + s.originX.get(r.w), oy = r.y + s.originY.get(r.h)
        var m = Matrix.translate(ox, oy)
        for t in s.transform {
            switch t {
            case .translate(let x, let y): m = m.concat(.translate(x.get(r.w), y.get(r.h)))
            case .scale(let x, let y): m = m.concat(.scale(x, y))
            case .rotate(let d): let k = d * .pi / 180, cs = Trig.cos(k), sn = Trig.sin(k); m = m.concat(Matrix(a: cs, b: sn, c: -sn, d: cs, e: 0, f: 0))
            case .skew(let x, let y): m = m.concat(Matrix(a: 1, b: Trig.tan(y * .pi / 180), c: Trig.tan(x * .pi / 180), d: 1, e: 0, f: 0))
            case .matrix(let a, let b, let cc, let d, let e, let f): m = m.concat(Matrix(a: a, b: b, c: cc, d: d, e: e, f: f))
            }
        }
        return m.concat(.translate(-ox, -oy))
    }
    private func grouped(_ s: ComputedStyle) -> Bool { s.opacity < 1 || s.blend != .normal || !s.filter.isEmpty || s.isolate }
    private func effects(_ b: Box) -> Bool {
        let s = b.style
        if s.opacity <= 0 { return false }
        c.save()
        if !s.transform.isEmpty {
            let m = matrix(b)
            if abs(m.det) < 1e-12 { c.restore(); return false }
            c.concat(m)
        }
        if grouped(s) { c.beginGroup(opacity: s.opacity, blend: s.blend, filters: s.filter, color: s.inh.color) }
        if let p = s.clipPath { clipPath(p, b.borderRect) }
        return true
    }
    private func endEffects(_ b: Box) {
        if grouped(b.style) { c.endGroup() }
        c.restore()
    }
    private func clipPath(_ p: ClipShape, _ r: Rect) {
        switch p {
        case .inset(let i, let rad):
            let q = r.inset(i[0].get(r.h), i[1].get(r.w), i[2].get(r.h), i[3].get(r.w))
            var k = Radii()
            k.tl = (rad[0].get(r.w), rad[0].get(r.h)); k.tr = (rad[1].get(r.w), rad[1].get(r.h)); k.br = (rad[2].get(r.w), rad[2].get(r.h)); k.bl = (rad[3].get(r.w), rad[3].get(r.h))
            c.clip(.rounded(q, k), evenOdd: false)
        case .circle(let rad, let ext, let x, let y):
            let cx = r.x + x.get(r.w), cy = r.y + y.get(r.h)
            let base = ((r.w * r.w + r.h * r.h) / 2).squareRoot()
            let d = [cx - r.x, r.right - cx, cy - r.y, r.bottom - cy]
            let k = rad?.get(base) ?? (ext == "farthest-side" ? d.max()! : d.min()!)
            c.clip(.ellipse(cx, cy, k, k), evenOdd: false)
        case .ellipse(let a, let b, let x, let y):
            let cx = r.x + x.get(r.w), cy = r.y + y.get(r.h)
            c.clip(.ellipse(cx, cy, a?.get(r.w) ?? min(cx - r.x, r.right - cx), b?.get(r.h) ?? min(cy - r.y, r.bottom - cy)), evenOdd: false)
        case .polygon(let eo, let pts):
            var l: [(Double, Double)] = []
            for i in stride(from: 0, to: pts.count - 1, by: 2) { l.append((r.x + pts[i].get(r.w), r.y + pts[i + 1].get(r.h))) }
            c.clip(.polygon(l), evenOdd: eo)
        }
    }

    // MARK: Boxes

    func radii(_ b: Box, _ r: Rect) -> Radii {
        let s = b.style
        var q = Radii()
        q.tl = (s.rTL[0].get(r.w), s.rTL[1].get(r.h)); q.tr = (s.rTR[0].get(r.w), s.rTR[1].get(r.h)); q.br = (s.rBR[0].get(r.w), s.rBR[1].get(r.h)); q.bl = (s.rBL[0].get(r.w), s.rBL[1].get(r.h))
        var f = 1.0
        for (a, sum) in [(r.w, q.tl.0 + q.tr.0), (r.w, q.bl.0 + q.br.0), (r.h, q.tl.1 + q.bl.1), (r.h, q.tr.1 + q.br.1)] where sum > a && sum > 0 { f = min(f, a / sum) }
        if f < 1 { q.tl = (q.tl.0 * f, q.tl.1 * f); q.tr = (q.tr.0 * f, q.tr.1 * f); q.br = (q.br.0 * f, q.br.1 * f); q.bl = (q.bl.0 * f, q.bl.1 * f) }
        return q
    }
    private func decorations(_ b: Box) {
        guard b.style.inh.visible, b.kind != .inline, b !== l.icb else { return }
        var r = b.borderRect
        if b.style.display.inner == .table, b.kind == .block { r = Rect(r.x, r.y + b.gridTop, r.w, b.gridHeight) }
        let q = radii(b, r)
        shadows(b, r, q, inset: false)
        if b !== propagated {
            let pad = r.inset(b.bT, b.bR, b.bB, b.bL)
            background(b, border: r, padding: pad, content: pad.inset(b.pT, b.pR, b.pB, b.pL), radii: q, positioning: nil)
        }
        shadows(b, r, q, inset: true)
        if b.collapsed == nil || !b.style.inh.collapse { borders(b, r, q, (b.bT, b.bR, b.bB, b.bL)) }
        if !b.tableRules.isEmpty { for k in b.tableRules { rule(k.rect.moved(b.absX, b.absY), k.style, k.color, horizontal: k.horizontal) } }
        if b.kind == .replaced, let im = b.image { replaced(b, im) }
    }
    private func replaced(_ b: Box, _ im: Bitmap) {
        let r = b.contentRect
        if r.isEmpty || im.width == 0 || im.height == 0 { return }
        let iw = Double(im.width), ih = Double(im.height)
        var d = r
        var k = 1.0
        switch b.style.objectFit {
        case "contain": k = min(r.w / iw, r.h / ih)
        case "cover": k = max(r.w / iw, r.h / ih)
        case "none": k = 1
        case "scale-down": k = min(1, min(r.w / iw, r.h / ih))
        default: k = 0
        }
        if k > 0 { d = Rect(r.x + (r.w - iw * k) / 2, r.y + (r.h - ih * k) / 2, iw * k, ih * k) }
        c.save()
        c.clip(.rounded(r, radii(b, b.borderRect).inset(b.bT + b.pT, b.bR + b.pR, b.bB + b.pB, b.bL + b.pL)), evenOdd: false)
        c.image(im, d)
        c.restore()
    }
    private func shadows(_ b: Box, _ r: Rect, _ q: Radii, inset: Bool) {
        for s in b.style.boxShadow.reversed() where s.inset == inset {
            let col = s.color.get(b.style.inh.color)
            c.save()
            if inset {
                let pr = r.inset(b.bT, b.bR, b.bB, b.bL), pq = q.inset(b.bT, b.bR, b.bB, b.bL)
                c.clip(.rounded(pr, pq), evenOdd: false)
                let hole = pr.inset(s.spread, s.spread, s.spread, s.spread).moved(s.x, s.y)
                let pad = s.blur * 3 + abs(s.x) + abs(s.y) + abs(s.spread) + 10
                let big = Rect(pr.x - pad, pr.y - pad, pr.w + 2 * pad, pr.h + 2 * pad)
                c.blurred(Path.rect(big).cutting(.rounded(hole, pq.inset(s.spread, s.spread, s.spread, s.spread))), col, sigma: s.blur / 2, evenOdd: true)
            } else {
                let pad = s.blur * 3 + abs(s.x) + abs(s.y) + abs(s.spread) + 10
                c.clip(Path.rect(Rect(r.x - pad, r.y - pad, r.w + 2 * pad, r.h + 2 * pad)).cutting(.rounded(r, q)), evenOdd: true)
                let sr = Rect(r.x - s.spread + s.x, r.y - s.spread + s.y, max(0, r.w + 2 * s.spread), max(0, r.h + 2 * s.spread))
                c.blurred(.rounded(sr, q.isZero ? q : q.inset(-s.spread, -s.spread, -s.spread, -s.spread)), col, sigma: s.blur / 2, evenOdd: false)
            }
            c.restore()
        }
    }
    private func outline(_ b: Box) {
        let s = b.style
        guard s.outlineS != .none, s.outlineS != .hidden, s.outlineW > 0, s.inh.visible, b.kind != .inline else { return }
        let o = s.outlineOff, w = s.outlineW
        let inner = Rect(b.absX - o, b.absY - o, b.w + 2 * o, b.h + 2 * o), outer = Rect(inner.x - w, inner.y - w, inner.w + 2 * w, inner.h + 2 * w)
        c.fill(Path.rect(outer).cutting(.rect(inner)), .color(s.outlineC.get(s.inh.color)), evenOdd: true)
    }

    private func inlineDecoration(_ f: LineFrag, _ b: Box) {
        let x = f.box
        guard x.style.inh.visible else { return }
        let r = f.rect.moved(b.absX, b.absY)
        let rtl = x.style.inh.direction == .rtl, clone = x.style.boxDecoClone
        let lf = clone || (rtl ? f.last : f.first), rt = clone || (rtl ? f.first : f.last)
        var q = radii(x, r)
        if !lf { q.tl = (0, 0); q.bl = (0, 0) }
        if !rt { q.tr = (0, 0); q.br = (0, 0) }
        shadows(x, r, q, inset: false)
        let bl = lf ? x.bL : 0, br = rt ? x.bR : 0
        let pad = r.inset(x.bT, br, x.bB, bl)
        background(x, border: r, padding: pad, content: pad.inset(x.pT, rt ? x.pR : 0, x.pB, lf ? x.pL : 0), radii: q, positioning: nil)
        borders(x, r, q, (x.bT, br, x.bB, bl))
    }

    // MARK: Text

    private func glyphList(_ f: LineFrag, _ b: Box) -> (GlyphRun, Double)? {
        guard case .text(let s, let e, let level, let hyphen) = f.kind, let d = b.inline else { return nil }
        let st = f.box.style, fnt = l.font(st)
        var run = GlyphRun(font: fnt, size: st.inh.fontSize, color: st.inh.color, glyphs: [])
        var x = b.absX + f.rect.x
        let y = b.absY + f.baseline
        let idx = level % 2 == 1 ? Array((s..<e).reversed()) : Array(s..<e)
        for i in idx {
            let u = d.units[i]
            var adv = u.adv
            if f.spaceExtra > 0, u.ch == 32 || u.ch == 0xA0, !(i == e - 1 && u.collapsible && adv == 0) { adv += f.spaceExtra }
            if u.ch != 9 && u.ch != 32 && u.ch != 0xA0 && !l.isInvisible(u.ch) {
                var g = u.glyph
                if level % 2 == 1, let m = Bidi.mirrors[u.ch] { g = fnt.glyph(m) }
                if g < fnt.glyphCount { run.glyphs.append((g, x, y, u.ch)) }
            }
            x += adv
        }
        if hyphen { let g = fnt.glyph(0x2D); run.glyphs.append((g, x, y, 0x2D)) }
        return (run, x)
    }
    private func text(_ f: LineFrag, _ b: Box) {
        let st = f.box.style
        guard st.inh.visible, let (run, _) = glyphList(f, b) else { return }
        let flip = b.style.inh.writingMode == .verticalLR && verticalAncestor(b)
        if flip {
            let mid = b.absY + f.rect.y + f.rect.h / 2
            c.save()
            c.concat(Matrix(a: 1, b: 0, c: 0, d: -1, e: 0, f: 2 * mid))
        }
        let decos = decorationsOf(f.box, b)
        let r = f.rect.moved(b.absX, b.absY), by = b.absY + f.baseline
        for d in decos { for k in d.lines where k != "line-through" { decorationLine(k, d, r, by, f.box) } }
        for sh in st.inh.textShadow.reversed() {
            var p = Path()
            for g in run.glyphs { p.ops += Path.glyph(run.font.outlines[g.id], scale: run.size / run.font.unitsPerEm, x: g.x + sh.x, y: g.y + sh.y).ops }
            c.blurred(p, sh.color.get(st.inh.color), sigma: sh.blur / 2, evenOdd: false)
        }
        if !run.glyphs.isEmpty { c.glyphs(run) }
        for d in decos where d.lines.contains("line-through") { decorationLine("line-through", d, r, by, f.box) }
        if flip { c.restore() }
    }
    private func verticalAncestor(_ b: Box) -> Bool {
        var q: Box? = b
        while let k = q { if let p = k.parent, p.vertical === k { return true }; q = k.offsetParent }
        return false
    }
    private struct Deco { var lines: Set<String>; var color: RGBA; var style: String; var thick: Double?; var offset: Double?; var box: Box }
    private func decorationsOf(_ t: Box, _ b: Box) -> [Deco] {
        var out: [Deco] = [], q = t.parent
        while let k = q {
            let s = k.style
            if !s.decoLine.isEmpty { out.append(Deco(lines: s.decoLine, color: s.decoColor.get(s.inh.color), style: s.decoStyle, thick: s.decoThick, offset: s.underlineOff, box: k)) }
            if k.isOOF || k.isFloat || k.isAtomic { break }
            q = k.parent
        }
        return out.reversed()
    }
    private func decorationLine(_ k: String, _ d: Deco, _ r: Rect, _ by: Double, _ t: Box) {
        let s = d.box.style, f = l.font(s), u = s.inh.fontSize / f.unitsPerEm
        let th = max(1, d.thick ?? f.underlineThick * u)
        let y: Double
        switch k {
        case "underline": y = by + (d.offset ?? max(1, -f.underlinePos * u))
        case "overline": y = by - l.metrics(s).ascent
        default: y = by - (f.xHeight > 0 ? f.xHeight : f.unitsPerEm / 2) * u / 2 - th / 2
        }
        switch d.style {
        case "double":
            c.fill(.rect(Rect(r.x, y, r.w, th)), .color(d.color), evenOdd: false)
            c.fill(.rect(Rect(r.x, y + th * 2, r.w, th)), .color(d.color), evenOdd: false)
        case "dotted", "dashed": rule(Rect(r.x, y, r.w, th), d.style == "dotted" ? .dotted : .dashed, d.color, horizontal: true)
        case "wavy":
            var p = Path()
            let amp = th * 1.2, step = th * 3
            var x = r.x
            p.move(x, y)
            var up = true
            while x < r.right { let n = min(x + step, r.right); p.cubic(x + step / 3, y + (up ? -amp : amp), x + step * 2 / 3, y + (up ? -amp : amp), n, y); x = n; up.toggle() }
            p.line(x, y + th)
            while x > r.x { let n = max(x - step, r.x); up.toggle(); p.cubic(x - step / 3, y + th + (up ? -amp : amp), x - step * 2 / 3, y + th + (up ? -amp : amp), n, y + th); x = n }
            p.close()
            c.fill(p, .color(d.color), evenOdd: false)
        default: c.fill(.rect(Rect(r.x, y, r.w, th)), .color(d.color), evenOdd: false)
        }
    }
    private func marker(_ b: Box) {
        guard let str = b.markerText, let ms = b.markerStyle, b.style.display.listItem, ms.inh.visible else { return }
        let f = l.font(ms), k = ms.inh.fontSize / f.unitsPerEm
        let by = b.absY + (b.baseline ?? l.strut(b.style).0)
        let rtl = b.style.inh.direction == .rtl
        // Bullets are drawn, so every font has them.
        let first = str.unicodeScalars.first?.value ?? 0
        let em = ms.inh.fontSize, gap = em * 0.5
        if [0x2022, 0x25E6, 0x25AA].contains(first) {
            let r = em * 0.18, cy = by - em * 0.3, cx = rtl ? b.absX + b.w + gap + r : b.absX - gap - r
            if first == 0x25AA { c.fill(.rect(Rect(cx - r, cy - r, 2 * r, 2 * r)), .color(ms.inh.color), evenOdd: false) } else if first == 0x2022 { c.fill(.ellipse(cx, cy, r, r), .color(ms.inh.color), evenOdd: false) } else {
                let o = max(1, em * 0.06)
                c.fill(Path.ellipse(cx, cy, r, r).cutting(.ellipse(cx, cy, r - o, r - o)), .color(ms.inh.color), evenOdd: true)
            }
            return
        }
        let gl = str.unicodeScalars.map { f.glyph($0.value) }
        let w = gl.reduce(0) { $0 + f.advances[$1] * k }
        var x = rtl ? b.absX + b.w : b.absX - w
        var run = GlyphRun(font: f, size: ms.inh.fontSize, color: ms.inh.color, glyphs: [])
        for (g, u) in zip(gl, str.unicodeScalars) { if u.value != 32 { run.glyphs.append((g, x, by, u.value)) }; x += f.advances[g] * k }
        if !run.glyphs.isEmpty { c.glyphs(run) }
    }
    /// Outlines of all text inside a box, for background-clip: text.
    func textPath(_ b: Box) -> Path {
        var p = Path()
        func add(_ k: Box) {
            for ln in k.lines { for f in ln.frags { if case .text = f.kind, let (run, _) = glyphList(f, k) {
                for g in run.glyphs { p.ops += Path.glyph(run.font.outlines[g.id], scale: run.size / run.font.unitsPerEm, x: g.x, y: g.y).ops }
            } } }
            for q in k.children where q.kind == .block { add(q) }
        }
        add(b)
        return p
    }
}
