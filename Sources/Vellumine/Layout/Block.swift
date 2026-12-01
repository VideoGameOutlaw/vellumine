struct Strut { var pos = 0.0, neg = 0.0
    mutating func add(_ m: Double) { if m >= 0 { pos = max(pos, m) } else { neg = min(neg, m) } }
    var sum: Double { pos + neg }
}

/// State of one block formatting context. Coordinates are relative to the border box of its root.
final class BFC {
    struct Float { var rect: Rect; var left: Bool; var box: Box }
    let root: Box
    var floats: [Float] = []
    var pendingFloats: [(Box, Box, Double, Double, Double?)] = []
    var pending: [Box] = []
    /// The last resolved block position, and the margins waiting below it.
    var y = 0.0, strut = Strut()
    var lastFloatTop = -Double.infinity
    /// The last in-flow box was empty and moved by clearance, so its margin stays inside its parent.
    var clearedEmpty = false
    /// Length of a column or page, for pushing content past breaks.
    var flow: FlowInfo?
    var placedAny = false
    init(_ r: Box) { root = r }

    func clearY(_ c: Clear) -> Double {
        var m = -Double.infinity
        for f in floats where c == .both || (c == .left) == f.left { m = max(m, f.rect.bottom) }
        return m
    }
    /// Free horizontal range between floats over a vertical range.
    func range(_ y: Double, _ h: Double, _ l: Double, _ r: Double) -> (Double, Double) {
        var a = l, b = r
        for f in floats where f.rect.h > 0 && f.rect.w > 0 && f.rect.y < y + max(h, 0.001) && f.rect.bottom > y + 0.0001 {
            if f.left { a = max(a, f.rect.right) } else { b = min(b, f.rect.x) }
        }
        return (a, b)
    }
    func nextBottom(_ y: Double) -> Double? { floats.filter { $0.rect.h > 0 && $0.rect.bottom > y + 0.0001 }.map(\.rect.bottom).min() }
    /// The first position at or below y where `w` fits over height `h`.
    func find(_ y: Double, _ w: Double, _ h: Double, _ l: Double, _ r: Double) -> (Double, Double, Double) {
        var y = y
        while true {
            let (a, b) = range(y, h, l, r)
            if max(0, b - a) >= w - 0.001 || (a <= l && b >= r) { return (y, a, max(a, b)) }
            guard let n = nextBottom(y) else { return (y, a, b) }
            y = n
        }
    }
}

extension Layouter {
    func layoutFlowRoot(_ b: Box, _ sp: Space, _ fixed: Double?) {
        let bfc = BFC(b)
        bfc.y = b.bT + b.pT
        if let f = page, b === icb { bfc.flow = f }
        b.baseline = nil; b.lastBaseline = nil
        b.bfcX = 0; b.bfcY = 0; b.bfcResolved = true
        let ph = b === icb ? viewport.height : childPercentH(b, sp, fixed)
        flowChildren(b, bfc, b.bL + b.pL, b.contentW, ph)
        resolve(bfc)
        var end = bfc.y + max(0, bfc.strut.sum)
        if bfc.strut.sum < 0 { end = bfc.y + bfc.strut.sum }
        let top = b.bT + b.pT
        end = max(end, bfc.floats.map(\.rect.bottom).max() ?? end)
        let content = max(0, end - top)
        b.h = finishHeight(b, sp, content: content, fixed: fixed)
        finishRoot(b, bfc)
    }
    func finishRoot(_ b: Box, _ bfc: BFC) {
        finishFlow(b)
        for f in bfc.floats { placeFloat(f) }
    }
    private func placeFloat(_ f: BFC.Float) {
        let c = f.box
        c.x = f.rect.x + c.mL - (c.offsetParent!.bfcX); c.y = f.rect.y + c.mT - (c.offsetParent!.bfcY)
    }
    /// Turns context coordinates into offsets from parents, and collects baselines.
    private func finishFlow(_ b: Box) {
        for c in b.children where !c.isInlineLevel && !c.isOOF && !c.isFloat {
            c.offsetParent = b
            c.x = c.bfcX - b.bfcX; c.y = c.bfcY - b.bfcY
            if !c.isRoot { finishFlow(c) }
            relative(c, b)
        }
        baselines(b)
    }
    func baselines(_ b: Box) {
        if !b.lines.isEmpty {
            b.baseline = b.lines.first!.baseline
            b.lastBaseline = b.lines.last!.baseline
            return
        }
        b.baseline = nil; b.lastBaseline = nil
        for c in b.children where !c.isInlineLevel && !c.isOOF && !c.isFloat {
            if c.kind == .replaced { continue }
            if b.baseline == nil, let k = c.baseline { b.baseline = c.y + k }
            if let k = c.lastBaseline { b.lastBaseline = c.y + k }
        }
    }
    /// Relative positioning. The block offset of percentages needs a definite containing block.
    func relative(_ c: Box, _ cb: Box) {
        c.relX = 0; c.relY = 0
        guard c.style.position == .relative else { return }
        let cw = cb.contentW, ch = cb.percentH
        if let l = c.style.left.resolve(cw), !(cb.style.inh.direction == .rtl && c.style.right.resolve(cw) != nil) { c.relX = l } else if let r = c.style.right.resolve(cw) { c.relX = -r }
        if let t = c.style.top.resolve(ch) { c.relY = t } else if let bt = c.style.bottom.resolve(ch) { c.relY = -bt }
    }

    /// Fixes the position of every box whose top edge was waiting on margins.
    func resolve(_ bfc: BFC) {
        let p = afterMargin(bfc)
        for b in bfc.pending { b.bfcY = p; b.bfcResolved = true }
        if !bfc.pending.isEmpty { bfc.y = p; bfc.strut = Strut() }
        bfc.pending = []
        flushFloats(bfc, p)
    }
    /// The position below the pending margins. A margin that reaches a break ends there.
    func afterMargin(_ bfc: BFC) -> Double {
        let p = bfc.y + bfc.strut.sum
        guard let f = bfc.flow, bfc.placedAny, bfc.strut.sum > 0 else { return p }
        let k = ((bfc.y - f.top - 0.001) / f.height).rounded(.down), end = f.top + (k + 1) * f.height
        return p > end ? end : p
    }
    private func flushFloats(_ bfc: BFC, _ y: Double) {
        let l = bfc.pendingFloats
        bfc.pendingFloats = []
        for (c, p, x, w, ph) in l { addFloat(c, p, bfc, y, x, w, ph) }
    }

    func flowChildren(_ p: Box, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?) {
        p.lines = []
        p.percentH = ph
        if p.hasInlineContent { inlineLayout(p, bfc, x, w, ph); return }
        for c in p.children {
            if c.isOOF {
                c.staticParent = p
                c.staticX = x - p.bfcX; c.staticW = w
                c.staticY = p.bfcResolved ? bfc.y + bfc.strut.sum - p.bfcY : p.bT + p.pT
                c.staticAlign = p.style.inh.direction == .rtl ? 2 : 0; c.staticH = 0; c.staticAlignY = 0
                continue
            }
            if c.isFloat {
                if p.bfcResolved { addFloat(c, p, bfc, bfc.y + bfc.strut.sum, x, w, ph) } else { bfc.pendingFloats.append((c, p, x, w, ph)) }
                continue
            }
            if c.isInlineLevel { continue }
            child(c, p, bfc, x, w, ph)
        }
        if p.style.display.listItem, p.markerText != nil, p.children.allSatisfy({ $0.isOOF }) {
            // An empty list item is as tall as its marker's line.
            resolve(bfc)
            bfc.y += p.style.lineHeightPx ?? 0
        }
    }

    func addFloat(_ c: Box, _ p: Box, _ bfc: BFC, _ y0: Double, _ x: Double, _ w: Double, _ ph: Double?) {
        layout(c, Space(cbW: w, cbH: ph, shrink: true))
        c.offsetParent = p
        relative(c, p)
        let left = c.style.float == .left
        var y = max(y0, bfc.lastFloatTop)
        if c.style.clear != .none { y = max(y, bfc.clearY(c.style.clear)) }
        let mw = c.w + c.mL + c.mR, mh = c.h + c.mT + c.mB
        let (fy, a, b) = bfc.find(y, mw, 0, x, x + w)
        if let f = bfc.flow { y = pushPast(fy, mh, f, bfc) } else { y = fy }
        bfc.lastFloatTop = y
        bfc.placedAny = true
        bfc.floats.append(BFC.Float(rect: Rect(left ? a : b - mw, y, mw, mh), left: left, box: c))
    }
    /// Moves a block past the next break if it would straddle it and fits on a page of its own.
    func pushPast(_ y: Double, _ h: Double, _ f: FlowInfo, _ bfc: BFC) -> Double {
        columnTallest = max(columnTallest, h)
        let r = y - f.top, k = (r / f.height).rounded(.down)
        let end = (k + 1) * f.height - (f.reserved.isEmpty ? 0 : f.reserved[Int(k)] ?? 0)
        if h <= f.height + 0.01 && r + h > end + 0.01 {
            columnShortage = min(columnShortage, r + h - (k + 1) * f.height)
            // There is nothing to break after at the top of the flow, where only margins precede.
            if !bfc.placedAny && k <= 0 && !f.isPage { columnOverflow = true; return y }
            return f.top + (k + 1) * f.height
        }
        return y
    }

    private func child(_ c: Box, _ p: Box, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?) {
        setEdges(c, w)
        if c.isRoot { rootChild(c, p, bfc, x, w, ph); return }
        let s = c.style
        c.bfcResolved = false
        c.lines = []
        breakBefore(c, p, bfc)
        // Horizontal sizing (CSS 2.1, 10.3.3).
        c.ratioHeight = false
        var cw = width(s.width, c, w, avail: w - c.mL - c.mR) ?? max(w - c.mL - c.mR, c.edgesW)
        let fixedH0 = height(s.height, c, ph).map { clampH($0, c, ph) }
        if s.width.isAuto, let h = fixedH0, let r = widthFromHeight(h, c) { cw = r; c.definiteRatioH = true } else { c.definiteRatioH = false }
        c.w = clampW(cw, c, w)
        c.bfcX = x + autoMargins(c, p, w)
        var cleared = false
        if s.clear != .none {
            // Clearance: the parent's position is fixed with the margins before this box.
            let est = bfc.y + { var t = bfc.strut; t.add(c.mT); return t }().sum
            if !bfc.pendingFloats.isEmpty, bfc.pendingFloats.contains(where: { s.clear == .both || (s.clear == .left) == ($0.0.style.float == .left) }) { resolve(bfc) }
            let cy = bfc.clearY(s.clear)
            if cy > est + 0.0001 {
                resolve(bfc)
                bfc.y = cy; bfc.strut = Strut()
                c.bfcY = cy; c.bfcResolved = true
                cleared = true
            }
        }
        if !c.bfcResolved {
            bfc.strut.add(c.mT)
            bfc.pending.append(c)
            if c.bT + c.pT > 0 { resolve(bfc) }
        }
        bfc.y += c.bfcResolved ? c.bT + c.pT : 0
        if s.breakInside.hasPrefix("avoid"), let f = bfc.flow { avoidBreak(c, p, bfc, f, x, w, ph, fixedH0) } else { inside(c, bfc, w, ph, fixedH0) }
        if c.h > 0 { bfc.clearedEmpty = false } else if cleared, abs(bfc.y - c.bfcY) < 0.0001 {
            // The margins of an empty cleared box collapse through it, above and below the clearance.
            bfc.clearedEmpty = true
            bfc.y = c.bfcY - c.mT
            bfc.strut = Strut()
            bfc.strut.add(c.mT); bfc.strut.add(c.mB)
        }
        if s.breakAfter == "page" || s.breakAfter == "always" || s.breakAfter == "column", let f = bfc.flow { resolve(bfc); forceBreak(bfc, f) }
    }
    private func inside(_ c: Box, _ bfc: BFC, _ w: Double, _ ph: Double?, _ fixedH: Double?) {
        let s = c.style
        var childPH = fixedH.map { max(0, $0 - c.edgesH) }
        let ratioH = fixedH == nil ? heightFromWidth(c.w, c).map { clampH($0, c, ph) } : nil
        if let r = ratioH { childPH = r - c.edgesH }
        flowChildren(c, bfc, c.bfcX + c.bL + c.pL, c.contentW, childPH)
        if !c.bfcResolved {
            // Nothing inside fixed the position. Zero height boxes collapse through.
            let h = fixedH ?? clampH(max(c.edgesH, ratioH ?? 0), c, ph)
            c.h = h
            if h > 0 || c.bB + c.pB > 0 {
                resolve(bfc)
                bfc.placedAny = true
                bfc.y = c.bfcY + h
                bfc.strut = Strut()
                bfc.strut.add(c.mB)
                return
            }
            let p = bfc.y + bfc.strut.sum
            bfc.strut.add(c.mB)
            if c.parent!.bfcResolved {
                for b in bfc.pending { b.bfcY = p; b.bfcResolved = true }
                bfc.pending = []
                flushFloats(bfc, p)
            }
            return
        }
        var strut = bfc.strut
        var intrinsic: Double
        if c.bB + c.pB > 0 || bfc.clearedEmpty {
            bfc.clearedEmpty = false
            intrinsic = max(c.bT + c.pT, bfc.y + strut.sum - c.bfcY) + c.bB + c.pB
            strut = Strut()
        } else { intrinsic = max(c.bT + c.pT, bfc.y - c.bfcY) }
        var h = fixedH ?? intrinsic
        if let r = ratioH { h = s.minH.isAuto && !s.scrolls ? max(r, intrinsic) : r }
        if fixedH == nil { h = clampH(h, c, ph) }
        c.h = h
        if h > 0 { bfc.placedAny = true }
        if abs(h - intrinsic) > 0.0001 || fixedH != nil { strut = Strut() }
        bfc.y = c.bfcY + h
        bfc.strut = strut
        bfc.strut.add(c.mB)
    }
    private func avoidBreak(_ c: Box, _ p: Box, _ bfc: BFC, _ f: FlowInfo, _ x: Double, _ w: Double, _ ph: Double?, _ fixedH: Double?) {
        if !c.bfcResolved { resolve(bfc) }
        let save = (bfc.y, bfc.strut, bfc.floats, bfc.lastFloatTop, c.bfcY), placed = bfc.placedAny
        bfc.flow = nil
        inside(c, bfc, w, ph, fixedH)
        bfc.flow = f; bfc.placedAny = placed
        let top = pushPast(c.bfcY, c.h, f, bfc)
        if top > c.bfcY + 0.01 {
            (bfc.y, bfc.strut, bfc.floats, bfc.lastFloatTop, _) = save
            bfc.y += top - save.4; c.bfcY = top
            inside(c, bfc, w, ph, fixedH)
        }
        if c.h > 0 { bfc.placedAny = true }
    }
    private func breakBefore(_ c: Box, _ p: Box, _ bfc: BFC) {
        guard let f = bfc.flow else { return }
        let b = c.style.breakBefore
        if b == "page" || b == "always" || b == "column" || b == "left" || b == "right" {
            resolve(bfc)
            if bfc.y > f.top + 0.01 { forceBreak(bfc, f) }
            if f.isPage, b == "left" || b == "right" {
                let k = Int(((bfc.y - f.top) / f.height + 0.001).rounded(.down))
                if (k % 2 == 0) != (b == "right") { bfc.y += f.height }
            }
        }
    }
    private func forceBreak(_ bfc: BFC, _ f: FlowInfo) {
        let r = bfc.y - f.top, k = (r / f.height - 0.0001).rounded(.up)
        bfc.y = f.top + max(0, k) * f.height
        bfc.strut = Strut()
    }

    /// Resolves auto margins and over-constraint; returns the left offset.
    private func autoMargins(_ c: Box, _ p: Box, _ w: Double) -> Double {
        let s = c.style, free = w - c.w - c.mL - c.mR
        if s.mL.isAuto && s.mR.isAuto { if free > 0 { c.mL = free / 2; c.mR = free / 2 } else if p.style.inh.direction == .rtl { c.mL = free } } else if s.mL.isAuto { if free > 0 { c.mL = free } else if p.style.inh.direction == .rtl { c.mL = free } } else if s.mR.isAuto { if free > 0 { c.mR = free } } else if p.style.inh.textAlign == .internalCenter && free > 0 { c.mL += free / 2 } else if p.style.inh.direction == .rtl { c.mL += free }
        return c.mL
    }

    /// A block that is a formatting context of its own: it avoids floats.
    private func rootChild(_ c: Box, _ p: Box, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?) {
        let s = c.style
        breakBefore(c, p, bfc)
        func attempt(_ y: Double) -> (Double, Double, Double) {
            var y = y
            let l = x + c.mL, r = x + w - c.mR
            var guardCount = 0
            while true {
                guardCount += 1
                var (a, b) = bfc.range(y, 0, l, r)
                // Floats that start lower down may narrow the range once the height is known.
                var blocked = false
                for _ in 0..<6 {
                    layout(c, Space(cbW: w, cbH: ph, forceW: autoWidth(c, w, max(0, b - a), ph), shrink: s.display.inner == .table))
                    setAuto(c)
                    let (a2, b2) = bfc.range(y, c.h, l, r)
                    if a2 <= a + 0.001 && max(0, b2 - a2) >= max(0, b - a) - 0.001 { break }
                    if b2 <= a2 && b > a { blocked = true; break }
                    (a, b) = (a2, b2)
                }
                if !blocked, c.w <= max(0, b - a) + 0.001 || (a <= l && b >= r) { return (y, a, b) }
                guard let n = bfc.nextBottom(y), guardCount < 200 else { return (y, a, b) }
                y = n
            }
        }
        func setAuto(_ c: Box) { c.mT = s.mT.get(w); c.mB = s.mB.get(w); c.mL = s.mL.get(w); c.mR = s.mR.get(w) }
        if s.clear != .none {
            let est = bfc.y + { var t = bfc.strut; t.add(c.mT); return t }().sum
            if !bfc.pendingFloats.isEmpty { resolve(bfc) }
            let cy = bfc.clearY(s.clear)
            if cy > est + 0.0001 { resolve(bfc); bfc.y = cy; bfc.strut = Strut(); c.mT = 0 }
        }
        var strut = bfc.strut
        strut.add(c.mT)
        var y = { let s = bfc.strut; bfc.strut = strut; defer { bfc.strut = s }; return afterMargin(bfc) }()
        if !p.bfcResolved {
            // First try with the margin collapsing through the parent; if that position is blocked, fix the parent first.
            if !bfc.pendingFloats.isEmpty {
                let saved = (bfc.floats, bfc.lastFloatTop, bfc.pendingFloats)
                flushFloats(bfc, y)
                let (fy, _, _) = attempt(y)
                if abs(fy - y) > 0.001 {
                    (bfc.floats, bfc.lastFloatTop, bfc.pendingFloats) = saved
                    resolve(bfc)
                    y = bfc.y
                } else { bfc.strut = strut; resolve(bfc); y = bfc.y }
            } else {
                let (fy, _, _) = attempt(y)
                if abs(fy - y) > 0.001 { resolve(bfc); y = bfc.y } else { bfc.strut = strut; resolve(bfc); y = bfc.y }
            }
        }
        var (fy, a, b) = attempt(y)
        if let f = bfc.flow {
            let q = pushPast(fy, c.h, f, bfc)
            if q > fy + 0.01, s.display.inner != .flow || s.breakInside.hasPrefix("avoid") || c.kind == .replaced { (fy, a, b) = attempt(q) }
        }
        // Margins position the box inside the free range.
        let free = b - a - c.w
        if s.mL.isAuto && s.mR.isAuto { if free > 0 { c.mL = free / 2; c.mR = free / 2 } ; c.bfcX = a + max(0, free / 2) } else if s.mL.isAuto { c.bfcX = a + max(0, free) } else if s.mR.isAuto { c.bfcX = a } else if p.style.inh.direction == .rtl { c.bfcX = b - c.w } else if p.style.inh.textAlign == .internalCenter { c.bfcX = a + max(0, free / 2) } else { c.bfcX = a }
        if p.style.inh.direction == .rtl, free < 0, s.mL.isAuto { c.bfcX = b - c.w }
        c.bfcY = fy; c.bfcResolved = true
        if c.h > 0 { bfc.placedAny = true }
        bfc.y = fy + c.h
        bfc.strut = Strut()
        bfc.strut.add(c.mB)
        if s.breakAfter == "page" || s.breakAfter == "always", let f = bfc.flow { forceBreak(bfc, f) }
    }
    /// The width forced on a root child beside floats, when its width is automatic.
    private func autoWidth(_ c: Box, _ cbW: Double, _ avail: Double, _ ph: Double?) -> Double? {
        let s = c.style
        if c.kind == .replaced || s.display.inner == .table { return nil }
        if !s.width.isAuto { return nil }
        if ratio(c) != nil, height(s.height, c, ph) != nil { return nil }
        if abs(avail - (cbW - c.mL - c.mR)) < 0.0001 { return nil }
        return clampW(max(avail, c.edgesW), c, cbW)
    }
}
