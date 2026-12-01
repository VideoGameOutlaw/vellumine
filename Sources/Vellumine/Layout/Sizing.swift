/// Computes geometry. One engine lays out one box tree.
final class Layouter {
    let fonts: FontSet
    let viewport: Viewport
    var fontCache: [String: Font] = [:]
    /// Number of independent layouts performed, for the incremental tests.
    var layoutCount = 0
    var page: FlowInfo?
    var icb: Box!
    var columnShortage = Double.infinity, columnTallest = 0.0, columnOverflow = false

    init(fonts: FontSet, viewport: Viewport) { self.fonts = fonts; self.viewport = viewport }

    func font(_ s: ComputedStyle) -> Font {
        let k = s.inh.family.joined(separator: ",") + "/\(s.inh.weight)/\(s.inh.italic)"
        if let f = fontCache[k] { return f }
        let f = fonts.match(s.inh)
        fontCache[k] = f
        return f
    }

    // MARK: Edges

    func setEdges(_ b: Box, _ cbW: Double) {
        let s = b.style
        b.bT = s.bT; b.bR = s.bR; b.bB = s.bB; b.bL = s.bL
        b.pT = s.pT.get(cbW); b.pR = s.pR.get(cbW); b.pB = s.pB.get(cbW); b.pL = s.pL.get(cbW)
        b.mT = s.mT.get(cbW); b.mR = s.mR.get(cbW); b.mB = s.mB.get(cbW); b.mL = s.mL.get(cbW)
        if let c = b.collapsed { b.bT = c.t; b.bR = c.r; b.bB = c.b; b.bL = c.l }
        if s.display.inner == .table && s.inh.collapse && b.kind == .block { b.pT = 0; b.pR = 0; b.pB = 0; b.pL = 0 }
    }

    // MARK: Resolving sizes to border box sizes

    /// A width property as a border box width.
    func width(_ l: Len, _ b: Box, _ cbW: Double?, avail: Double? = nil) -> Double? {
        if l == .minContent || l == .maxContent || l == .fitContent, let h = height(b.style.height, b, nil), let w = widthFromHeight(h, b) { return w }
        switch l {
        case .minContent: return intrinsic(b).0
        case .maxContent: return intrinsic(b).1
        case .fitContent: let (mn, mx) = intrinsic(b); return max(mn, min(mx, avail ?? cbW.map { $0 - b.mL - b.mR } ?? .infinity))
        case .fitFn(let k): let (mn, mx) = intrinsic(b); return k.resolve(cbW).map { max(mn, min(mx, $0)) }
        case .stretch: return (avail ?? cbW.map { $0 - b.mL - b.mR }).map { max($0, b.edgesW) }
        default:
            guard let v = l.resolve(cbW) else { return nil }
            return b.style.borderBox ? max(v, b.edgesW) : max(0, v) + b.edgesW
        }
    }
    func height(_ l: Len, _ b: Box, _ cbH: Double?) -> Double? {
        guard let v = l.resolve(cbH) else { if l == .stretch, let h = cbH { return max(b.edgesH, h - b.mT - b.mB) }; return nil }
        return b.style.borderBox ? max(v, b.edgesH) : max(0, v) + b.edgesH
    }
    func clampW(_ v: Double, _ b: Box, _ cbW: Double?, ignoreMinMax: Bool = false) -> Double {
        var r = v
        if let m = width(b.style.maxW, b, cbW) { r = min(r, m) }
        if let m = width(b.style.minW, b, cbW) { r = max(r, m) }
        else if b.style.minW.isAuto, b.style.aspect != nil, b.kind != .replaced, !b.style.scrolls, b.style.width.isAuto, b.definiteRatioH { r = max(r, min(intrinsicContentMin(b), width(b.style.maxW, b, cbW) ?? .infinity)) }
        return max(r, b.edgesW)
    }
    func clampH(_ v: Double, _ b: Box, _ cbH: Double?) -> Double {
        var r = v
        if let m = height(b.style.maxH, b, cbH) { r = min(r, m) }
        if let m = height(b.style.minH, b, cbH) { r = max(r, m) }
        return max(r, b.edgesH)
    }
    private func intrinsicContentMin(_ b: Box) -> Double { intrinsic(b).0 }

    /// Preferred aspect ratio as width over height, and whether it applies to the border box.
    func ratio(_ b: Box) -> (Double, Bool)? {
        if let a = b.style.aspect, !(b.style.aspectAuto && b.kind == .replaced && b.natural.map { $0.0 > 0 && $0.1 > 0 } == true) { return (a, b.style.borderBox && !b.style.aspectAuto) }
        if b.kind == .replaced, let n = b.natural, n.0 > 0, n.1 > 0 { return (n.0 / n.1, false) }
        return nil
    }
    func widthFromHeight(_ h: Double, _ b: Box) -> Double? {
        guard let (r, bb) = ratio(b) else { return nil }
        return bb ? max(h * r, b.edgesW) : max(0, h - b.edgesH) * r + b.edgesW
    }
    func heightFromWidth(_ w: Double, _ b: Box) -> Double? {
        guard let (r, bb) = ratio(b) else { return nil }
        return bb ? max(w / r, b.edgesH) : max(0, w - b.edgesW) / r + b.edgesH
    }

    /// Used border box size of a replaced element.
    func replacedSize(_ b: Box, _ sp: Space) -> (Double, Double) {
        var w = sp.forceW ?? width(b.style.width, b, sp.cbW), h = sp.forceH ?? height(b.style.height, b, sp.cbH)
        let nat = b.natural ?? (0, 0)
        let minW = width(b.style.minW, b, sp.cbW) ?? b.edgesW, maxW = max(minW, width(b.style.maxW, b, sp.cbW) ?? .infinity)
        let minH = height(b.style.minH, b, sp.cbH) ?? b.edgesH, maxH = max(minH, height(b.style.maxH, b, sp.cbH) ?? .infinity)
        func cw(_ v: Double) -> Double { max(minW, min(maxW, v)) }
        func ch(_ v: Double) -> Double { max(minH, min(maxH, v)) }
        if let x = w, sp.forceW == nil { w = cw(x) }
        if let x = h, sp.forceH == nil { h = ch(x) }
        if let w, let h { return (w, h) }
        if let w { return (w, sp.forceH ?? ch(heightFromWidth(w, b) ?? nat.1 + b.edgesH)) }
        if let h { return (sp.forceW ?? cw(widthFromHeight(h, b) ?? nat.0 + b.edgesW), h) }
        let w0 = nat.0 + b.edgesW, h0 = nat.1 + b.edgesH
        guard ratio(b) != nil, nat.0 > 0, nat.1 > 0 else { return (cw(w0), ch(h0)) }
        // The constraint table of CSS 2.1, 10.4, on content sizes.
        let cw0 = nat.0, ch0 = heightFromWidth(w0, b)! - b.edgesH
        let mnw = minW - b.edgesW, mxw = maxW - b.edgesW, mnh = minH - b.edgesH, mxh = maxH - b.edgesH
        var rw = cw0, rh = ch0
        if cw0 > mxw && ch0 > mxh { if mxw / cw0 <= mxh / ch0 { rw = mxw; rh = max(mnh, mxw * ch0 / cw0) } else { rw = max(mnw, mxh * cw0 / ch0); rh = mxh } } else if cw0 < mnw && ch0 < mnh {
            if mnw / cw0 <= mnh / ch0 { rw = min(mxw, mnh * cw0 / ch0); rh = mnh } else { rw = mnw; rh = min(mxh, mnw * ch0 / cw0) }
        } else if cw0 < mnw && ch0 > mxh { rw = mnw; rh = mxh } else if cw0 > mxw && ch0 < mnh { rw = mxw; rh = mnh } else if cw0 > mxw { rw = mxw; rh = max(mxw * ch0 / cw0, mnh) } else if cw0 < mnw { rw = mnw; rh = min(mnw * ch0 / cw0, mxh) } else if ch0 > mxh { rw = max(mxh * cw0 / ch0, mnw); rh = mxh } else if ch0 < mnh { rw = min(mnh * cw0 / ch0, mxw); rh = mnh }
        return (rw + b.edgesW, rh + b.edgesH)
    }

    // MARK: Intrinsic widths

    /// Min-content and max-content border box widths of the contents, before the width properties.
    func intrinsic(_ b: Box) -> (Double, Double) {
        if let c = b.cachedIntrinsic { return (c.0 + b.edgesW, c.1 + b.edgesW) }
        let r = intrinsicContent(b)
        b.cachedIntrinsic = r
        return (r.0 + b.edgesW, r.1 + b.edgesW)
    }
    private func intrinsicContent(_ b: Box) -> (Double, Double) {
        if b.kind == .replaced { let (w, _) = replacedSize(b, Space(cbW: 0, cbH: nil)); let c = w - b.edgesW; return (c, c) }
        switch b.style.display.inner {
        case .flex: return flexIntrinsic(b)
        case .grid: return gridIntrinsic(b)
        case .table: let t = tableIntrinsic(b); return (max(0, t.0 - b.edgesW), max(0, t.1 - b.edgesW))
        default: break
        }
        if let v = b.vertical { return verticalIntrinsic(b, v) }
        if let p = b.parent, b.isColumnSet {
            let n = p.style.colCount ?? 1
            let (mn, mx) = flowIntrinsic(b), g = Double(n - 1) * columnGap(p)
            let cw = p.style.colWidth.resolve(nil)
            if p.style.colCount == nil { return (min(cw ?? mn, mn), max(cw ?? 0, mx)) }
            return (mn * Double(n) + g, max(mx, cw ?? 0) * Double(n) + g)
        }
        return flowIntrinsic(b)
    }
    func columnGap(_ b: Box) -> Double { b.style.colGap == .normal ? b.style.inh.fontSize : b.style.colGap.get(0) }

    private func flowIntrinsic(_ b: Box) -> (Double, Double) {
        if b.hasInlineContent || b.lines.count > 0 && b.children.contains(where: \.isInlineLevel) { return inlineIntrinsic(b) }
        var mn = 0.0, mx = 0.0, fl = 0.0, fr = 0.0
        for c in b.children where !c.isOOF {
            let (a, z) = contribution(c)
            if c.isFloat {
                if c.style.clear != .none { if c.style.clear != .right { mx = max(mx, fl + fr); fl = 0 }; if c.style.clear != .left { mx = max(mx, fl + fr); fr = 0 } }
                mn = max(mn, a)
                if c.style.float == .left { fl += max(0, z) } else { fr += max(0, z) }
                mx = max(mx, fl + fr)
                continue
            }
            if c.style.clear != .none { if c.style.clear != .right { fl = 0 }; if c.style.clear != .left { fr = 0 } }
            mn = max(mn, a)
            if c.isRoot { mx = max(mx, fl + fr + z); if fl + fr > 0 { fl = 0; fr = 0 } } else { mx = max(mx, z); if fl + fr > 0 { fl = 0; fr = 0 } }
        }
        return (mn, mx)
    }

    /// Margin box contribution to the parent's intrinsic width.
    func contribution(_ c: Box) -> (Double, Double) {
        setEdges(c, 0)
        let s = c.style
        let m = (s.mL.hasPercent ? 0 : c.mL) + (s.mR.hasPercent ? 0 : c.mR)
        var mn: Double, mx: Double
        if c.kind == .replaced {
            let (w, _) = replacedSize(c, Space(cbW: 0, cbH: nil))
            mn = s.maxW.hasPercent ? c.edgesW : w; mx = w
            if s.width.hasPercent { mx = (c.natural?.0 ?? 0) + c.edgesW; mn = c.edgesW }
            return (mn + m, mx + m)
        }
        if s.display.inner == .table {
            let t = tableIntrinsic(c)
            mn = t.0; mx = t.1
        } else if let w = s.width.hasPercent || s.width.isAuto ? nil : width(s.width, c, 0, avail: .infinity) {
            if s.width == .fitContent || s.width == .stretch { (mn, mx) = intrinsic(c) } else { mn = w; mx = w }
        } else if let h = height(s.height, c, nil), let w = widthFromHeight(h, c), s.width.isAuto {
            mn = w; mx = w
        } else { (mn, mx) = intrinsic(c) }
        if !s.maxW.hasPercent, let x = width(s.maxW, c, 0, avail: .infinity) { mn = min(mn, x); mx = min(mx, x) }
        if !s.minW.hasPercent, let x = width(s.minW, c, 0, avail: .infinity) { mn = max(mn, x); mx = max(mx, x) }
        return (max(mn, c.edgesW) + m, max(mx, c.edgesW) + m)
    }

    /// Shrink-to-fit border box width.
    func shrinkWidth(_ b: Box, avail: Double) -> Double {
        let (mn, mx) = intrinsic(b)
        return max(mn, min(mx, avail))
    }

    // MARK: Independent layout

    /// Lays out a formatting context root: sets its size and everything inside it. Margins must be set by the caller through `setEdges`.
    func layout(_ b: Box, _ sp: Space) {
        if !b.dirty, b.lastSpace == sp { return }
        layoutCount += 1
        setEdges(b, sp.cbW)
        b.dirty = false
        if let v = b.vertical { layoutVertical(b, sp, v) } else if b.isColumnSet { layoutColumnSet(b, sp) } else if b.kind == .replaced {
            (b.w, b.h) = replacedSize(b, sp)
            b.baseline = nil
        } else {
            let w = sp.forceW ?? usedWidth(b, sp)
            b.w = w
            let h = sp.forceH ?? usedHeight(b, sp)
            switch b.style.display.inner {
            case .flex: layoutFlex(b, sp, h)
            case .grid: layoutGrid(b, sp, h)
            case .table: layoutTable(b, sp, h)
            default: layoutFlowRoot(b, sp, h)
            }
        }
        b.lastSpace = sp
    }
    /// The size a box would have, without keeping the layout.
    func measure(_ b: Box, _ sp: Space) -> (Double, Double, Double?, Double?) {
        if let m = b.measure.first(where: { $0.0 == sp }) { return (m.1, m.2, m.3, m.4) }
        layout(b, sp)
        if b.measure.count > 6 { b.measure.removeFirst() }
        b.measure.append((sp, b.w, b.h, b.baseline, b.lastBaseline))
        return (b.w, b.h, b.baseline, b.lastBaseline)
    }

    func usedWidth(_ b: Box, _ sp: Space) -> Double {
        let s = b.style
        if s.display.inner == .table { return tableWidth(b, sp) }
        let avail = sp.cbW - b.mL - b.mR
        var w: Double
        b.definiteRatioH = false
        if let x = width(s.width, b, sp.cbW, avail: avail) { w = x } else if let h = sp.forceH ?? height(s.height, b, sp.cbH).map({ clampH($0, b, sp.cbH) }), let x = widthFromHeight(h, b) {
            w = x; b.definiteRatioH = true
        } else if sp.shrink { w = shrinkWidth(b, avail: avail) } else { w = max(avail, b.edgesW) }
        if s.width.isAuto, !b.definiteRatioH, let (_, _) = ratio(b) {
            // Transferred block-axis limits.
            if let mh = height(s.maxH, b, sp.cbH), let x = widthFromHeight(mh, b), sp.shrink { w = min(w, x) }
            if let mh = height(s.minH, b, sp.cbH), let x = widthFromHeight(mh, b), sp.shrink { w = max(w, x) }
        }
        return clampW(w, b, sp.cbW)
    }
    /// Definite border box height, or nil when it depends on the contents.
    func usedHeight(_ b: Box, _ sp: Space) -> Double? {
        if sp.cellPass == 9 { b.ratioHeight = false; return nil }
        if sp.cellPass == 8 { b.ratioHeight = heightFromWidth(b.w, b) != nil; return nil }
        if let h = height(b.style.height, b, sp.cbH) { return clampH(h, b, sp.cbH) }
        if b.style.height.isAuto || b.style.height.hasPercent, b.style.display.inner != .table, let h = heightFromWidth(b.w, b) {
            b.ratioHeight = true
            return nil
        }
        b.ratioHeight = false
        return nil
    }
    /// The final border box height once the content height is known.
    func finishHeight(_ b: Box, _ sp: Space, content: Double, fixed: Double?) -> Double {
        if let fixed { return fixed }
        var h = content + b.edgesH
        if b.ratioHeight, let r = heightFromWidth(b.w, b) {
            let auto = b.style.minH.isAuto && !b.style.scrolls
            h = auto ? max(r, min(h, height(b.style.maxH, b, sp.cbH) ?? .infinity)) : r
        }
        return sp.cellPass >= 8 ? h : clampH(h, b, sp.cbH)
    }
    /// Percentage base for the children's heights.
    func childPercentH(_ b: Box, _ sp: Space, _ fixed: Double?) -> Double? {
        guard let fixed else {
            if b.ratioHeight, let r = heightFromWidth(b.w, b) { return clampH(r, b, sp.cbH) - b.edgesH }
            return nil
        }
        if sp.forceH != nil && !sp.forceHDefinite { return nil }
        return max(0, fixed - b.edgesH)
    }
}
