/// Multi-column containers and vertical writing. Both lay their contents out in a simple space of
/// their own; rectangles are mapped to the page when they are read or painted.
extension Layouter {
    func layoutColumnSet(_ b: Box, _ sp: Space) {
        let p = b.parent!, s = p.style
        b.w = sp.forceW ?? sp.cbW
        let gap = columnGap(p), W = b.w
        var n = s.colCount ?? Int.max
        if let cw = s.colWidth.resolve(nil) { n = min(n, max(1, Int(((W + gap) / (max(cw, 1) + gap)).rounded(.down)))) }
        n = max(1, n)
        let cw = max(0, (W - gap * Double(n - 1)) / Double(n))
        func run(_ h: Double) -> (Double, Double) {
            let bfc = BFC(b)
            b.bfcX = 0; b.bfcY = 0; b.bfcResolved = true
            columnShortage = .infinity; columnOverflow = false
            bfc.flow = FlowInfo(height: h, width: cw, gap: gap, count: n, top: 0, left: 0)
            flowChildren(b, bfc, 0, cw, nil)
            resolve(bfc)
            let end = max(bfc.y + bfc.strut.sum, bfc.floats.map(\.rect.bottom).max() ?? 0)
            finishRoot(b, bfc)
            return (end, columnShortage)
        }
        columnTallest = 0
        let total = run(1e9).0, tallest = columnTallest
        let limit = sp.cbH ?? p.style.maxH.resolve(nil).map { max(1, $0) }
        var H: Double
        if !s.colFillBalance, let l = sp.cbH { H = max(1, l) } else {
            H = max(1, total / Double(n), tallest)
            if let l = limit { H = min(H, l) }
            for _ in 0..<60 {
                let (end, short) = run(H)
                let cols = Int((end / H - 0.001).rounded(.up))
                if cols <= n && !columnOverflow { break }
                if let l = limit, H >= l { break }
                H += short.isFinite && short > 0 ? short : max(1, (end - H * Double(n)) / Double(n))
                if let l = limit { H = min(H, l) }
            }
        }
        let end = run(H).0
        b.flow = FlowInfo(height: H, width: cw, gap: gap, count: n, top: 0, left: 0)
        let used = Int((end / H - 0.001).rounded(.up))
        b.h = used <= 1 && s.colFillBalance ? end : s.colFillBalance || used > 1 ? (used > 1 ? H : end) : min(H, end)
        if sp.cbH != nil && !s.colFillBalance { b.h = H }
        b.flowLength = end
        b.baseline = nil; b.lastBaseline = nil
    }

    func layoutVertical(_ b: Box, _ sp: Space, _ inner: Box) {
        let s = b.style
        let h = sp.forceH ?? height(s.height, b, sp.cbH).map { clampH($0, b, sp.cbH) }
        let availInline = h.map { $0 - b.edgesH } ?? sp.cbH ?? viewport.height
        let blockSize = sp.forceW ?? (s.width.isAuto ? nil : width(s.width, b, sp.cbW).map { clampW($0, b, sp.cbW) })
        layout(inner, Space(cbW: max(0, availInline), cbH: nil, forceH: blockSize.map { max(0, $0 - b.edgesW) }, shrink: h == nil))
        let w = sp.forceW ?? (width(s.width, b, sp.cbW) ?? (sp.shrink || s.width.isAuto && b.isAtomic || b.isFloat ? inner.h + b.edgesW : max(sp.cbW - b.mL - b.mR, b.edgesW)))
        b.w = clampW(w, b, sp.cbW)
        b.h = h ?? clampH(inner.w + b.edgesH, b, sp.cbH)
        inner.x = b.bL + b.pL; inner.y = b.bT + b.pT; inner.offsetParent = b
        b.baseline = nil; b.lastBaseline = nil
    }
    func verticalIntrinsic(_ b: Box, _ inner: Box) -> (Double, Double) {
        let h = height(b.style.height, b, nil).map { $0 - b.edgesH } ?? viewport.height
        layout(inner, Space(cbW: max(0, h), cbH: nil, shrink: true))
        return (inner.h, inner.h)
    }

    /// Maps a rectangle from the coordinates of `b`'s contents to the page, possibly in pieces.
    func mapped(_ r: Rect, from b: Box) -> [Rect] {
        var rs = [r], q: Box? = b.offsetParent
        if b.kind == .inline || b.kind == .text, let p = b.offsetParent { q = p }
        while let k = q {
            if let f = k.flow, !f.isPage { rs = rs.flatMap { slices($0, k, f) } }
            if let o = k.parent, o.vertical === k { rs = rs.map { verticalRect($0, o) } }
            q = k.offsetParent
        }
        return rs
    }
    private func slices(_ r: Rect, _ b: Box, _ f: FlowInfo) -> [Rect] {
        let y0 = r.y - b.absY
        func col(_ y: Double) -> Int { max(0, Int((y / f.height + 0.0001).rounded(.down))) }
        let a = col(y0), z = max(a, r.h > 0 ? Int(((y0 + r.h) / f.height - 0.0001).rounded(.up)) - 1 : a)
        return (a...min(z, a + 500)).map { k in
            let top = max(y0, Double(k) * f.height), bot = k == z ? y0 + r.h : Double(k + 1) * f.height
            return Rect(r.x + Double(k) * (f.width + f.gap), b.absY + top - Double(k) * f.height, r.w, max(0, bot - top))
        }
    }
    func verticalRect(_ r: Rect, _ o: Box) -> Rect {
        let c = o.contentRect
        let lx = r.x - c.x, ly = r.y - c.y
        if o.style.inh.writingMode == .verticalRL { return Rect(c.right - ly - r.h, c.y + lx, r.h, r.w) }
        return Rect(c.x + ly, c.y + lx, r.h, r.w)
    }
}

extension ComputedStyle {
    func transposed() -> ComputedStyle { var s = self; s.v = v.transposed(); return s }
}
extension StyleValues {
    /// The style as seen by vertical layout: left is the inline start and top the block start.
    func transposed() -> StyleValues {
        var s = self
        let rl = inh.writingMode == .verticalRL
        (s.width, s.height, s.minW, s.minH, s.maxW, s.maxH) = (height, width, minH, minW, maxH, maxW)
        if let a = aspect { s.aspect = 1 / a }
        func turn<T>(_ t: T, _ r: T, _ b: T, _ l: T) -> (T, T, T, T) { rl ? (r, b, l, t) : (l, b, r, t) }
        (s.mT, s.mR, s.mB, s.mL) = turn(mT, mR, mB, mL)
        (s.pT, s.pR, s.pB, s.pL) = turn(pT, pR, pB, pL)
        (s.bwT, s.bwR, s.bwB, s.bwL) = turn(bwT, bwR, bwB, bwL)
        (s.bsT, s.bsR, s.bsB, s.bsL) = turn(bsT, bsR, bsB, bsL)
        (s.bcT, s.bcR, s.bcB, s.bcL) = turn(bcT, bcR, bcB, bcL)
        (s.top, s.right, s.bottom, s.left) = turn(top, right, bottom, left)
        (s.overflowX, s.overflowY, s.bgPosX, s.bgPosY) = (overflowY, overflowX, bgPosY, bgPosX)
        return s
    }
}
