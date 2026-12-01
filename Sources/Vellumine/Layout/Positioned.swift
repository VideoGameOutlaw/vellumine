/// Out of flow, sticky and final positions.
extension Layouter {
    /// Absolute coordinates of a box whose ancestors are already placed.
    func absolute(_ b: Box) {
        guard let p = b.offsetParent else { b.absX = b.x; b.absY = b.y; return }
        var x = p.absX + b.x + b.relX, y = p.absY + b.y + b.relY
        // Relative inline ancestors between this box and its block container.
        var q = b.parent
        while let k = q, k !== p, k.kind == .inline { x += k.relX; y += k.relY; q = k.parent }
        if let k = b.inlineParent { var r: Box? = k; while let z = r, z.kind == .inline { x += z.relX; y += z.relY; r = z.parent } }
        b.absX = x; b.absY = y
    }
    /// Walks the tree, placing everything and laying out absolutely positioned boxes when they are met.
    func finalize(_ root: Box) {
        absolute(root)
        place(root)
        sticky(root)
    }
    /// Places a box that was laid out on its own at a point of the page.
    func placeAt(_ b: Box, _ x: Double, _ y: Double) {
        b.offsetParent = nil
        b.x = x; b.y = y
        absolute(b)
        place(b)
    }
    private func place(_ b: Box) {
        for c in b.children {
            if c.isOOF { positioned(c) } else if c.kind == .inline || c.kind == .text || c.kind == .br {
                if c.offsetParent == nil { c.offsetParent = b.kind == .inline ? b.offsetParent : b }
                if let p = c.offsetParent { c.absX = p.absX; c.absY = p.absY }
            } else { if c.offsetParent == nil { c.offsetParent = b }; absolute(c) }
            place(c)
        }
    }
    func containingBlock(_ c: Box) -> Box {
        var p = c.parent
        while let q = p {
            if c.style.position == .fixed ? q.style.isContainingBlockForFixed : q.style.isContainingBlockForAbs { return q }
            if q === icb { return q }
            p = q.parent
        }
        return icb
    }
    /// The containing block rectangle in absolute coordinates.
    func cbRect(_ cb: Box, _ c: Box) -> Rect {
        if cb === icb { return Rect(0, 0, viewport.width, viewport.height) }
        if cb.kind == .inline {
            var rx = 0.0, ry = 0.0
            var q: Box? = cb
            while let z = q, z.kind == .inline { rx += z.relX; ry += z.relY; q = z.parent }
            guard let p = cb.offsetParent, let f = cb.frags.first, let l = cb.frags.last else { return Rect(cb.absX, cb.absY, 0, 0) }
            let x0 = f.x + cb.bL, y0 = f.y + cb.bT, x1 = l.right - cb.bR, y1 = l.bottom - cb.bB
            return Rect(p.absX + rx + x0, p.absY + ry + y0, max(0, x1 - x0), max(0, y1 - y0))
        }
        let r = cb.paddingRect
        if let a = c.oofArea { return Rect(r.x + a.x, r.y + a.y, a.w, a.h) }
        return r
    }

    private func positioned(_ c: Box) {
        let cb = containingBlock(c)
        if cb.style.display.inner == .grid, cb.kind == .block { c.oofArea = gridArea(c, cb) }
        let r = cbRect(cb, c), s = c.style
        let rtl = cb.style.inh.direction == .rtl
        setEdges(c, r.w)
        var l = s.left.resolve(r.w), rr = s.right.resolve(r.w), t = s.top.resolve(r.h), bt = s.bottom.resolve(r.h)
        // The static position rectangle.
        let sp = c.staticParent ?? c.parent!
        let sx = sp.absX + c.staticX, sy = sp.absY + c.staticY
        let autoX = l == nil && rr == nil, autoY = t == nil && bt == nil
        // Width.
        var w: Double
        var availW = r.w - (l ?? 0) - (rr ?? 0) - c.mL - c.mR
        if autoX {
            switch c.staticAlign {
            case 0: availW = r.right - sx - c.mL - c.mR
            case 2: availW = sx + c.staticW - r.x - c.mL - c.mR
            default: let mid = sx + c.staticW / 2; availW = 2 * min(mid - r.x, r.right - mid) - c.mL - c.mR
            }
        }
        let cbH: Double? = r.h
        var hDef = height(s.height, c, cbH)
        let jSelf = s.justifySelf.kind, aSelf = s.alignSelf.kind
        let stretchX = jSelf == .auto || jSelf == .normal || jSelf == .stretch, stretchY = aSelf == .auto || aSelf == .normal || aSelf == .stretch
        if hDef == nil, t != nil, bt != nil, c.kind != .replaced, stretchY, s.display.inner != .table, s.height.isAuto, !(ratio(c) != nil && s.width.isAuto && !(l != nil && rr != nil)), ratio(c) == nil {
            hDef = max(c.edgesH, r.h - t! - bt! - c.mT - c.mB)
        }
        if let h = hDef { hDef = clampH(h, c, cbH) }
        let space: Space
        if c.kind == .replaced {
            let z = replacedSize(c, Space(cbW: r.w, cbH: cbH))
            w = z.0; hDef = z.1
            space = Space(cbW: r.w, cbH: cbH)
        } else {
            if s.display.inner == .table { w = tableWidth(c, Space(cbW: r.w, cbH: cbH, shrink: true)) } else if let x = width(s.width, c, r.w, avail: availW) { w = x } else if let h = hDef, let x = widthFromHeight(h, c) { w = x } else if l != nil, rr != nil, stretchX { w = max(c.edgesW, availW) } else { w = shrinkWidth(c, avail: availW) }
            if s.display.inner != .table { w = clampW(w, c, r.w) }
            space = Space(cbW: r.w, cbH: cbH, forceW: w, forceH: s.display.inner == .table ? nil : hDef)
        }
        layout(c, space)
        w = c.w
        let h = c.h
        setEdges(c, r.w)
        // Horizontal position.
        if autoX {
            let x: Double
            switch c.staticAlign {
            case 0: x = sx + c.mL
            case 2: x = sx + c.staticW - c.mR - w
            default: x = sx + (c.staticW - w - c.mL - c.mR) / 2 + c.mL
            }
            c.absX = x
        } else {
            if let a = l, let z = rr {
                // Insets that cross leave an empty range at the start edge.
                let free = max(0, r.w - a - z) - w - c.mL - c.mR
                if s.mL.isAuto && s.mR.isAuto { if free < 0 { if rtl { c.mL = free } else { c.mR = free } } else { c.mL = free / 2; c.mR = free / 2 } } else if s.mL.isAuto { c.mL = free } else if s.mR.isAuto { c.mR = free } else if !stretchX {
                    l = a + alignShift(jSelf.resolved(rtl: rtl, selfRTL: c.style.inh.direction == .rtl), free, rtl); rr = nil
                } else if rtl { l = nil }
            }
            if let a = l { c.absX = r.x + a + c.mL } else { c.absX = r.right - rr! - c.mR - w }
        }
        if autoY {
            switch c.staticAlignY {
            case 1: c.absY = sy + (c.staticH - h - c.mT - c.mB) / 2 + c.mT
            case 2: c.absY = sy + c.staticH - c.mB - h
            default: c.absY = sy + c.mT
            }
        } else {
            if let a = t, let z = bt {
                let free = max(0, r.h - a - z) - h - c.mT - c.mB
                if s.mT.isAuto && s.mB.isAuto { c.mT = free / 2; c.mB = free / 2 } else if s.mT.isAuto { c.mT = free } else if s.mB.isAuto { c.mB = free } else if !stretchY { t = a + alignShift(aSelf, free, false); bt = nil }
            }
            if let a = t { c.absY = r.y + a + c.mT } else { c.absY = r.bottom - bt! - c.mB - h }
        }
        c.offsetParent = cb
        c.x = c.absX - cb.absX; c.y = c.absY - cb.absY
    }
    private func alignShift(_ k: AlignKind, _ free: Double, _ rtl: Bool) -> Double {
        switch k {
        case .center: return free / 2
        case .end, .flexEnd, .selfEnd, .lastBaseline: return rtl ? 0 : free
        default: return rtl ? free : 0
        }
    }

    /// Sticky boxes move within their containing block so that they stay inside the scrollport, which here is never scrolled.
    private func sticky(_ b: Box) {
        for c in b.children {
            if c.kind == .block, c.style.position == .sticky, let cb = c.offsetParent {
                var p = c.parent
                while let q = p, !q.style.scrolls, q !== icb { p = q.parent }
                let port = p === icb || p == nil ? Rect(0, 0, viewport.width, viewport.height) : p!.paddingRect
                let s = c.style
                let area = cb === icb ? Rect(0, 0, viewport.width, .infinity) : cb.contentRect
                var dx = 0.0, dy = 0.0
                if let v = s.bottom.resolve(port.h) { dy = min(dy, max(min(0, port.bottom - v - (c.absY + c.h)), min(0, area.y - (c.absY - c.mT)))) }
                if let v = s.top.resolve(port.h), c.absY + dy < port.y + v { dy += min(port.y + v - c.absY - dy, max(0, area.bottom - (c.absY + dy + c.h + c.mB))) }
                if let v = s.right.resolve(port.w) { dx = min(dx, max(min(0, port.right - v - (c.absX + c.w)), min(0, area.x - (c.absX - c.mL)))) }
                if let v = s.left.resolve(port.w), c.absX + dx < port.x + v { dx += min(port.x + v - c.absX - dx, max(0, area.right - (c.absX + dx + c.w + c.mR))) }
                if dx != 0 || dy != 0 { c.walk { $0.absX += dx; $0.absY += dy } }
            }
            sticky(c)
        }
    }

    /// Client rectangles of a box: one per inline fragment.
    func rects(_ b: Box) -> [Rect] {
        if b.kind == .inline {
            guard let p = b.offsetParent else { return [] }
            var rx = 0.0, ry = 0.0
            var q: Box? = b
            while let z = q, z.kind == .inline { rx += z.relX; ry += z.relY; q = z.parent }
            return b.frags.flatMap { mapped($0.moved(p.absX + rx, p.absY + ry), from: b) } + b.continuations.flatMap { rects($0) }
        }
        return mapped(Rect(b.absX, b.absY, b.w, b.h), from: b)
    }
}
