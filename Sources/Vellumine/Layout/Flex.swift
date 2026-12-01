/// Flexible box layout, following the numbered algorithm of the specification.
/// Main and cross sizes are border box sizes unless a name says otherwise.
extension Layouter {
    final class FlexItem {
        let box: Box
        var base = 0.0, hypo = 0.0, main = 0.0, cross = 0.0, frozen = false, violation = 0.0
        var minMain = 0.0, maxMain = Double.infinity
        var mainPos = 0.0, crossPos = 0.0, baselineOffset = 0.0
        var stretched = false, baselineAligned = false, lastBaseline = false
        init(_ b: Box) { box = b }
    }
    struct FlexLine { var items: [FlexItem]; var cross = 0.0; var pos = 0.0; var asc = 0.0; var desc = 0.0; var lastDesc = 0.0 }

    private func isRow(_ b: Box) -> Bool { b.style.flexDir.hasPrefix("row") }
    private func mainMargins(_ c: Box, _ row: Bool) -> Double { row ? c.mL + c.mR : c.mT + c.mB }
    private func crossMargins(_ c: Box, _ row: Bool) -> Double { row ? c.mT + c.mB : c.mL + c.mR }

    func flexIntrinsic(_ b: Box) -> (Double, Double) {
        let row = isRow(b), kids = b.children.filter { !$0.isOOF }
        var mn = 0.0, mx = 0.0
        let gap = row ? b.style.colGap.get(0) : 0
        for c in kids {
            var (a, z) = contribution(c)
            if row, b.style.flexWrap == "nowrap", c.style.height.isAuto, c.style.width.isAuto, let h = height(b.style.height, b, nil), ratio(c) != nil, alignOf(c, b) == .stretch || alignOf(c, b) == .normal,
                let w = widthFromHeight(clampH(max(c.edgesH, h - b.edgesH - c.mT - c.mB), c, nil), c) {
                a = w + c.mL + c.mR; z = a
            }
            if row {
                // Contributions are limited by the flex base size when the item cannot grow or shrink.
                let s = c.style
                let m = (s.mL.hasPercent ? 0 : c.mL) + (s.mR.hasPercent ? 0 : c.mR)
                if !s.basis.isAuto, !s.basis.hasPercent, let fb = width(s.basis, c, nil, avail: .infinity) {
                    let f = fb + m
                    if !s.basisContent {
                        if s.grow == 0 { a = min(a, f); z = min(z, f) }
                        if s.shrink == 0 { a = max(a, f); z = max(z, f) }
                        let lo = flexAutoMin(c, row: true, cbMain: nil, cbCross: nil) + m
                        a = max(a, lo); z = max(z, lo)
                    }
                }
                if b.style.flexWrap == "nowrap" { mn += a } else { mn = max(mn, a) }
                mx += z
            } else { mn = max(mn, a); mx = max(mx, z) }
        }
        if !row, b.style.flexWrap != "nowrap", let full = height(b.style.height, b, nil) {
            // The columns of a wrapping container with a height stand side by side.
            let limit = max(0, clampH(full, b, nil) - b.edgesH), rowGap = b.style.rowGap.get(limit)
            var total = 0.0, line = 0.0, used = 0.0, count = 0
            for c in kids.enumerated().sorted(by: { ($0.element.style.order, $0.offset) < ($1.element.style.order, $1.offset) }).map(\.element) {
                let (_, z) = contribution(c)
                setEdges(c, 0)
                let base = flexBase(c, row: false, mainDef: limit, crossSize: z - c.mL - c.mR, cw: z, ch: limit)
                let outer = clampH(max(base, flexAutoMin(c, row: false, cbMain: limit, cbCross: nil, crossSize: z - c.mL - c.mR, cbW: z)), c, limit) + c.mT + c.mB
                if used > 0, used + rowGap + outer > limit + 0.005 { total += line; line = 0; used = 0; count += 1 }
                used += (used > 0 ? rowGap : 0) + outer
                line = max(line, z)
            }
            mx = max(mx, total + line + b.style.colGap.get(0) * Double(count))
        }
        if row, kids.count > 1 { mx += gap * Double(kids.count - 1); if b.style.flexWrap == "nowrap" { mn += gap * Double(kids.count - 1) } }
        return (mn, mx)
    }

    /// The used minimum main size, including the automatic minimum.
    private func flexAutoMin(_ c: Box, row: Bool, cbMain: Double?, cbCross: Double?, crossSize: Double? = nil, cbW: Double = 0) -> Double {
        let s = c.style
        if row {
            if !s.minW.isAuto { return max(c.edgesW, width(s.minW, c, cbMain) ?? 0) }
            if s.scrolls { return c.edgesW }
            var content = c.kind == .replaced ? replacedSize(c, Space(cbW: cbMain ?? 0, cbH: cbCross)).0 : intrinsic(c).0
            if s.display.inner == .table && c.kind == .block { content = tableIntrinsic(c).0 }
            if c.kind == .replaced || s.aspect != nil {
                if let h = crossSize ?? height(s.height, c, cbCross), let t = widthFromHeight(clampH(h, c, cbCross), c) { content = c.kind == .replaced ? t : max(t, content) }
                if let h = height(s.minH, c, cbCross), let t = widthFromHeight(h, c) { content = max(content, t) }
                if let h = height(s.maxH, c, cbCross), let t = widthFromHeight(h, c) { content = min(content, t) }
            }
            if let x = width(s.maxW, c, cbMain) { content = min(content, x) }
            if let w = s.width.isAuto ? nil : width(s.width, c, cbMain, avail: cbMain) {
                let spec = min(w, width(s.maxW, c, cbMain) ?? .infinity)
                return max(c.edgesW, min(spec, content))
            }
            return max(c.edgesW, content)
        }
        if !s.minH.isAuto { return max(c.edgesH, height(s.minH, c, cbMain) ?? 0) }
        if s.scrolls { return c.edgesH }
        var content: Double
        if c.kind == .replaced {
            content = heightFromWidth(crossSize ?? replacedSize(c, Space(cbW: cbW, cbH: cbMain)).0, c) ?? replacedSize(c, Space(cbW: cbW, cbH: cbMain)).1
        } else { content = contentHeight(c, cbW, crossSize, ratio: s.height.isAuto) }
        if let x = height(s.maxH, c, cbMain) { content = min(content, x) }
        if let h = height(s.height, c, cbMain) {
            let spec = min(h, height(s.maxH, c, cbMain) ?? .infinity)
            return max(c.edgesH, min(spec, content))
        }
        return max(c.edgesH, content)
    }
    /// The height of the contents at a width, ignoring the height property.
    func contentHeight(_ c: Box, _ cbW: Double, _ w: Double?, ratio: Bool = true) -> Double {
        if c.style.display.inner == .flex, !isRow(c), c.style.flexWrap != "nowrap", let h = height(c.style.height, c, nil) {
            // The lines of a wrapping column depend on its height.
            layout(c, Space(cbW: cbW, cbH: nil, forceW: w, forceH: h, shrink: w == nil))
            return c.naturalH
        }
        let sp = Space(cbW: cbW, cbH: nil, forceW: w, forceHDefinite: false, shrink: w == nil, cellPass: ratio ? 8 : 9)
        return measure(c, sp).1
    }

    func layoutFlex(_ b: Box, _ sp: Space, _ fixed: Double?) {
        if fixed == nil, b.ratioHeight {
            // The contents set a minimum for the height that the aspect ratio gives.
            b.ratioHeight = false
            layoutFlex(b, sp, nil)
            b.ratioHeight = true
            layoutFlex(b, sp, finishHeight(b, sp, content: b.contentH, fixed: nil))
            return
        }
        let s = b.style, row = isRow(b)
        let rtl = s.inh.direction == .rtl
        let cw = b.contentW
        let chDef = childPercentH(b, sp, fixed)
        let chFixed = fixed.map { max(0, $0 - b.edgesH) } ?? chDef
        let mainDef: Double? = row ? cw : chFixed
        // Percentages may still be indefinite when a size is imposed from outside.
        let pct = chDef, mainPct: Double? = row ? cw : chDef
        b.percentH = chDef
        let minH = height(s.minH, b, sp.cbH).map { max(0, $0 - b.edgesH) } ?? 0, maxH = height(s.maxH, b, sp.cbH).map { max(0, $0 - b.edgesH) } ?? .infinity
        let gapMain = row ? s.colGap.get(cw) : (s.rowGap.resolve(chFixed) ?? s.rowGap.get(0)), gapCross = row ? (s.rowGap.resolve(chFixed) ?? s.rowGap.get(0)) : s.colGap.get(cw)
        let wrap = s.flexWrap != "nowrap"
        let lineCrossDef: Double? = row ? chFixed : cw

        // 1-3. Items and their base sizes.
        var items: [FlexItem] = []
        for c in b.children where !c.isOOF { items.append(FlexItem(c)) }
        items = items.enumerated().sorted { ($0.element.box.style.order, $0.offset) < ($1.element.box.style.order, $1.offset) }.map(\.element)
        for it in items {
            let c = it.box, cs = c.style
            setEdges(c, cw)
            let al = alignOf(c, b)
            let crossAuto = row ? cs.height.isAuto : cs.width.isAuto
            let autoMargin = row ? cs.mT.isAuto || cs.mB.isAuto : cs.mL.isAuto || cs.mR.isAuto
            it.stretched = (al == .stretch || al == .normal) && crossAuto && !autoMargin
            it.baselineAligned = (al == .baseline || row && al == .lastBaseline) && !autoMargin
            it.lastBaseline = al == .lastBaseline
            // Definite cross size, which transfers through an aspect ratio.
            var crossSize: Double?
            if row {
                if let h = height(cs.height, c, pct) { crossSize = clampH(h, c, pct) } else if it.stretched, !wrap, let k = pct { crossSize = clampH(max(c.edgesH, k - c.mT - c.mB), c, pct) }
            } else {
                if let w = width(cs.width, c, cw, avail: cw - c.mL - c.mR) { crossSize = clampW(w, c, cw) } else if it.stretched, !wrap { crossSize = clampW(max(c.edgesW, cw - c.mL - c.mR), c, cw) }
            }
            it.minMain = flexAutoMin(c, row: row, cbMain: mainPct, cbCross: row ? pct : cw, crossSize: crossSize, cbW: cw)
            it.maxMain = (row ? width(cs.maxW, c, cw) : height(cs.maxH, c, pct)) ?? .infinity
            it.base = flexBase(c, row: row, mainDef: mainPct, crossSize: crossSize, cw: cw, ch: pct)
            it.hypo = max(it.minMain, min(it.maxMain, it.base))
        }
        // 5. Lines.
        var lines: [FlexLine] = []
        // A column container without a height still wraps at its maximum height.
        let wrapLimit = mainDef ?? (maxH.isFinite ? maxH : .infinity)
        if !wrap { lines = [FlexLine(items: items)] } else {
            var cur: [FlexItem] = [], used = 0.0
            for it in items {
                let o = it.hypo + mainMargins(it.box, row)
                if !cur.isEmpty, used + gapMain + o > wrapLimit + 0.005 { lines.append(FlexLine(items: cur)); cur = []; used = 0 }
                used += (cur.isEmpty ? 0 : gapMain) + o
                cur.append(it)
            }
            if !cur.isEmpty { lines.append(FlexLine(items: cur)) }
        }
        // 4. Container main size.
        var main = mainDef ?? 0
        if mainDef == nil {
            let m = lines.map { l in l.items.reduce(0) { $0 + $1.hypo + mainMargins($1.box, row) } + gapMain * Double(max(0, l.items.count - 1)) }.max() ?? 0
            main = max(minH, min(maxH, m))
        }
        b.naturalH = (row ? 0 : (lines.map { l in l.items.reduce(0) { $0 + $1.hypo + mainMargins($1.box, row) } + gapMain * Double(max(0, l.items.count - 1)) }.max() ?? 0)) + b.edgesH
        // 6. Flexible lengths, then 7. cross sizes of the items.
        for li in lines.indices {
            resolveFlex(lines[li].items, main - gapMain * Double(max(0, lines[li].items.count - 1)), row)
            for it in lines[li].items {
                let c = it.box
                if row {
                    var h: Double?
                    if let x = height(c.style.height, c, pct) { h = clampH(x, c, pct) }
                    if h == nil, it.stretched, !wrap, let k = lineCrossDef { h = clampH(max(c.edgesH, k - c.mT - c.mB), c, pct) }
                    let m = measure(c, Space(cbW: cw, cbH: pct, forceW: it.main, forceH: h))
                    it.cross = m.1
                } else {
                    var w: Double
                    if let x = width(c.style.width, c, cw, avail: cw - c.mL - c.mR) { w = clampW(x, c, cw) } else if it.stretched, !wrap { w = clampW(max(c.edgesW, cw - c.mL - c.mR), c, cw) } else if c.kind == .replaced || ratio(c) != nil, let x = widthFromHeight(it.main, c), !it.stretched || wrap { w = clampW(x, c, cw) } else if c.style.display.inner == .table { w = measure(c, Space(cbW: cw, cbH: pct, shrink: true)).0 } else { w = clampW(shrinkWidth(c, avail: cw - c.mL - c.mR), c, cw) }
                    it.cross = w
                }
            }
        }
        // 8. Cross size of the lines.
        for li in lines.indices {
            var asc = -Double.infinity, desc = -Double.infinity, other = 0.0, lAsc = -Double.infinity, lDesc = -Double.infinity
            for it in lines[li].items {
                let c = it.box
                let outer = it.cross + crossMargins(c, row)
                if it.baselineAligned && !row {
                    // In columns the start edges of the boxes serve as baselines.
                    let a = rtl ? c.mR : c.mL
                    it.baselineOffset = a
                    asc = max(asc, a); desc = max(desc, outer - a)
                } else if it.baselineAligned {
                    let m = measure(c, Space(cbW: cw, cbH: pct, forceW: it.main, forceH: forcedCross(it, pct)))
                    if it.lastBaseline {
                        let a = c.mT + (m.3 ?? it.cross)
                        it.baselineOffset = a
                        lAsc = max(lAsc, a); lDesc = max(lDesc, outer - a)
                    } else {
                        let a = c.mT + (m.2 ?? it.cross)
                        it.baselineOffset = a
                        asc = max(asc, a); desc = max(desc, outer - a)
                    }
                } else { other = max(other, outer) }
            }
            lines[li].asc = asc; lines[li].desc = desc; lines[li].lastDesc = lDesc
            lines[li].cross = max(other, asc + desc, lAsc + lDesc)
        }
        if !wrap, let k = lineCrossDef { lines[0].cross = k }
        if !wrap, row, lineCrossDef == nil { lines[0].cross = max(minH, min(maxH, lines[0].cross)) }
        // 9. Stretch lines.
        let total = lines.reduce(0) { $0 + $1.cross } + gapCross * Double(max(0, lines.count - 1))
        var crossSize = lineCrossDef ?? total
        if row && lineCrossDef == nil { crossSize = max(minH, min(maxH, crossSize)) }
        let ac = s.alignContent.kind
        if wrap, ac == .normal || ac == .stretch, crossSize > total, !lines.isEmpty {
            let add = (crossSize - total) / Double(lines.count)
            for i in lines.indices { lines[i].cross += add }
        }
        // Chromium fits the items of a wrapping column into their line, not into the container.
        if wrap, !row {
            for l in lines { for it in l.items where !it.stretched && it.box.style.width.isAuto && it.box.kind != .replaced && ratio(it.box) == nil && it.box.style.display.inner != .table {
                it.cross = clampW(shrinkWidth(it.box, avail: l.cross - crossMargins(it.box, row)), it.box, cw)
            } }
        }
        // 11. Used cross size.
        for l in lines { for it in l.items where it.stretched {
            let c = it.box
            let t = l.cross - crossMargins(c, row)
            it.cross = row ? clampH(max(c.edgesH, t), c, pct) : clampW(max(c.edgesW, t), c, cw)
        } }
        // 12-13. Main axis alignment.
        let reverse = s.flexDir.hasSuffix("reverse"), flipMain = reverse != (row && rtl)
        for l in lines {
            var free = main - gapMain * Double(max(0, l.items.count - 1)) - l.items.reduce(0) { $0 + $1.main + mainMargins($1.box, row) }
            let autos = l.items.reduce(0) { $0 + autoMain($1.box, row) }
            if autos > 0, free > 0 {
                let each = free / Double(autos)
                for it in l.items {
                    let c = it.box
                    if row { if c.style.mL.isAuto { c.mL = each }; if c.style.mR.isAuto { c.mR = each } } else { if c.style.mT.isAuto { c.mT = each }; if c.style.mB.isAuto { c.mB = each } }
                }
                free = 0
            }
            var (pos, between) = distribute(s.justifyContent, free, l.items.count, flip: flipMain, row: row, rtl: rtl)
            for it in l.items {
                it.mainPos = pos
                pos += it.main + mainMargins(it.box, row) + gapMain + between
            }
            if flipMain { for it in l.items { it.mainPos = main - it.mainPos - it.main - mainMargins(it.box, row) } }
        }
        // 14-16. Cross axis.
        let total2 = lines.reduce(0) { $0 + $1.cross } + gapCross * Double(max(0, lines.count - 1))
        var (lp, lb) = wrap ? distribute(s.alignContent, crossSize - total2, lines.count, flip: false, row: !row, rtl: false, content: true, wrapReverse: s.flexWrap == "wrap-reverse") : (0, 0)
        for i in lines.indices { lines[i].pos = lp; lp += lines[i].cross + gapCross + lb }
        let wrapRev = s.flexWrap == "wrap-reverse"
        for l in lines {
            for it in l.items {
                let c = it.box
                let free = l.cross - it.cross - crossMargins(c, row)
                var off = 0.0
                let a0 = row ? c.style.mT.isAuto : c.style.mL.isAuto, a1 = row ? c.style.mB.isAuto : c.style.mR.isAuto
                if a0 || a1 {
                    let f = max(0, free)
                    let share = a0 && a1 ? f / 2 : f
                    if row { if a0 { c.mT = share }; if a1 { c.mB = share } } else { if a0 { c.mL = share }; if a1 { c.mR = share } }
                } else {
                    let al = alignOf(c, b)
                    let crossRTL = !row && rtl
                    var k = al.resolved(rtl: crossRTL, selfRTL: !row && c.style.inh.direction == .rtl)
                    if (b.style.alignItems.safe && c.style.alignSelf.kind == .auto || c.style.alignSelf.safe) && free < 0 { k = wrapRev ? .flexEnd : .flexStart }
                    switch k {
                    case .center: off = free / 2
                    case .flexEnd: off = free
                    case .end: if wrapRev { off = 0 } else { off = free }
                    case .start: if wrapRev { off = free } else { off = 0 }
                    case .baseline: off = l.asc - it.baselineOffset
                        if wrapRev { off = l.desc - (it.cross + crossMargins(c, row) - it.baselineOffset) }
                    case .lastBaseline where row: off = l.cross - l.lastDesc - it.baselineOffset
                    case .lastBaseline: off = free
                    default: off = 0
                    }
                }
                it.crossPos = l.pos + off
                if wrapRev { it.crossPos = crossSize - l.pos - l.cross + (l.cross - off - it.cross - crossMargins(c, row)) }
            }
        }
        // Final sizes.
        let contentMain = row ? cw : main
        b.h = fixed ?? finishHeight(b, sp, content: row ? crossSize : contentMain, fixed: nil)
        for l in lines { for it in l.items {
            let c = it.box
            let mT = c.mT, mB = c.mB, mL = c.mL, mR = c.mR
            if row {
                let def = it.stretched || height(c.style.height, c, pct) != nil || ratio(c) != nil
                layout(c, Space(cbW: cw, cbH: pct, forceW: it.main, forceH: it.cross, forceHDefinite: def))
            } else { layout(c, Space(cbW: cw, cbH: pct, forceW: it.cross, forceH: it.main, forceHDefinite: pct != nil || height(c.style.height, c, nil) != nil || ratio(c) != nil)) }
            (c.mT, c.mB, c.mL, c.mR) = (mT, mB, mL, mR)
            c.offsetParent = b
            let mp = it.mainPos
            var cp = it.crossPos
            if !row && rtl { cp = crossSize - cp - it.cross - crossMargins(c, row) }
            if row { c.x = b.bL + b.pL + mp + c.mL; c.y = b.bT + b.pT + cp + c.mT } else { c.x = b.bL + b.pL + cp + c.mL; c.y = b.bT + b.pT + mp + c.mT }
            relative(c, b)
        } }
        // Static positions of absolutely positioned children.
        for c in b.children where c.isOOF { flexStatic(c, b, row, rtl) }
        // Baseline of the container.
        b.baseline = nil; b.lastBaseline = nil
        let colRev = !row && reverse
        if let l = wrapRev ? lines.last : lines.first, let f = colRev ? l.items.last : l.items.first {
            let it = l.items.first { row && $0.baselineAligned && !$0.lastBaseline } ?? f
            b.baseline = it.box.y + (it.box.baseline ?? it.box.h)
        }
        if let l = wrapRev ? lines.first : lines.last, let f = colRev ? l.items.first : l.items.last {
            let it = l.items.first { row && $0.baselineAligned && $0.lastBaseline } ?? f
            b.lastBaseline = it.box.y + (it.box.lastBaseline ?? it.box.h)
        }
    }
    private func forcedCross(_ it: FlexItem, _ ch: Double?) -> Double? {
        let c = it.box
        if let x = height(c.style.height, c, ch) { return clampH(x, c, ch) }
        return nil
    }
    private func autoMain(_ c: Box, _ row: Bool) -> Int {
        let a = row ? c.style.mL.isAuto : c.style.mT.isAuto, z = row ? c.style.mR.isAuto : c.style.mB.isAuto
        return (a ? 1 : 0) + (z ? 1 : 0)
    }
    func alignOf(_ c: Box, _ b: Box) -> AlignKind {
        let k = c.style.alignSelf.kind
        return k == .auto ? b.style.alignItems.kind : k
    }

    private func flexBase(_ c: Box, row: Bool, mainDef: Double?, crossSize: Double?, cw: Double, ch: Double?) -> Double {
        let s = c.style
        var basis = s.basis
        if basis.isAuto && !s.basisContent { basis = row ? s.width : s.height }
        if row {
            if !basis.isAuto {
                if basis.hasPercent && mainDef == nil { } else if let w = width(basis, c, mainDef, avail: cw - c.mL - c.mR) { return max(w, c.edgesW) }
            }
            if let h = crossSize, let w = widthFromHeight(h, c) { return w }
            if c.kind == .replaced { return replacedSize(c, Space(cbW: cw, cbH: ch)).0 }
            if s.display.inner == .table { return tableIntrinsic(c).1 }
            let limit = height(s.maxH, c, ch).flatMap { widthFromHeight($0, c) } ?? .infinity
            return min(intrinsic(c).1, limit)
        }
        if !basis.isAuto, let h = height(basis, c, mainDef) { return max(h, c.edgesH) }
        if let w = crossSize, let h = heightFromWidth(w, c) { return h }
        if c.kind == .replaced { return replacedSize(c, Space(cbW: cw, cbH: ch)).1 }
        return contentHeight(c, cw, crossSize)
    }

    /// 9.7 Resolving flexible lengths.
    private func resolveFlex(_ items: [FlexItem], _ avail: Double, _ row: Bool) {
        func edges(_ it: FlexItem) -> Double { row ? it.box.edgesW : it.box.edgesH }
        let sumHypo = items.reduce(0) { $0 + $1.hypo + mainMargins($1.box, row) }
        let grow = sumHypo < avail
        for it in items {
            it.frozen = false; it.main = it.base
            let f = grow ? it.box.style.grow : it.box.style.shrink
            if f == 0 || (grow && it.base > it.hypo) || (!grow && it.base < it.hypo) { it.frozen = true; it.main = it.hypo }
        }
        func freeSpace() -> Double { avail - items.reduce(0) { $0 + ($1.frozen ? $1.main : $1.base) + mainMargins($1.box, row) } }
        let initial = freeSpace()
        for _ in 0...(items.count + 1) {
            let un = items.filter { !$0.frozen }
            if un.isEmpty { break }
            var remaining = freeSpace()
            let sum = un.reduce(0) { $0 + (grow ? $1.box.style.grow : $1.box.style.shrink) }
            if sum < 1, abs(initial * sum) < abs(remaining) { remaining = initial * sum }
            for it in un { it.main = it.base }
            if remaining != 0 {
                if grow { for it in un { it.main = it.base + remaining * it.box.style.grow / sum } } else {
                    let scaled = un.reduce(0) { $0 + $1.box.style.shrink * max(0, $1.base - edges($1)) }
                    for it in un { it.main = it.base + (scaled > 0 ? remaining * it.box.style.shrink * max(0, it.base - edges(it)) / scaled : 0) }
                }
            }
            var total = 0.0
            for it in un {
                let c = max(it.minMain, min(it.maxMain, max(it.main, edges(it))))
                it.violation = c - it.main
                it.main = c
                total += it.violation
            }
            for it in un where abs(total) < 1e-9 || (total > 0 && it.violation > 0) || (total < 0 && it.violation < 0) { it.frozen = true }
        }
    }

    /// Start offset and extra gap for content distribution.
    func distribute(_ a: Align, _ free: Double, _ n: Int, flip: Bool, row: Bool, rtl: Bool, content: Bool = false, wrapReverse: Bool = false) -> (Double, Double) {
        var k = a.kind
        if n == 0 { return (0, 0) }
        if free < 0 && (a.safe || k == .spaceBetween || k == .spaceAround || k == .spaceEvenly || k == .stretch || k == .normal) { k = a.safe || k == .spaceAround || k == .spaceEvenly ? .start : .flexStart }
        switch k {
        case .center: return (free / 2, 0)
        case .flexEnd: return (free, 0)
        case .end, .right, .left, .start:
            // These ignore the direction of the flex flow.
            let wantEnd: Bool
            if k == .left || k == .right { wantEnd = row && (k == .right) != rtl } else { wantEnd = k == .end }
            let reversed = content ? wrapReverse : (flip != (row && rtl))
            return (wantEnd != reversed ? free : 0, 0)
        case .spaceBetween: return (0, n > 1 ? free / Double(n - 1) : 0)
        case .spaceAround: return (free / Double(n) / 2, free / Double(n))
        case .spaceEvenly: return (free / Double(n + 1), free / Double(n + 1))
        default: return (0, 0)
        }
    }
    private func flexStatic(_ c: Box, _ b: Box, _ row: Bool, _ rtl: Bool) {
        c.staticParent = b
        c.staticX = b.bL + b.pL; c.staticY = b.bT + b.pT
        c.staticW = b.contentW; c.staticH = b.contentH
        let rev = b.style.flexDir.hasSuffix("reverse"), wr = b.style.flexWrap == "wrap-reverse"
        func m(_ k: AlignKind) -> Int {
            switch k {
            case .center, .spaceAround, .spaceEvenly: return 1
            case .flexEnd: return rev ? 0 : 2
            case .end: return 2
            case .start: return 0
            case .right: return row ? (rtl ? 0 : 2) : 0
            case .left: return row && rtl ? 2 : 0
            default: return rev ? 2 : 0
            }
        }
        func x(_ k: AlignKind) -> Int {
            switch k {
            case .center: return 1
            case .end, .selfEnd: return 2
            case .flexEnd, .lastBaseline: return wr ? 0 : 2
            case .start, .selfStart: return 0
            default: return wr ? 2 : 0
            }
        }
        let mn = m(b.style.justifyContent.kind), cr = x(alignOf(c, b))
        func flip(_ v: Int) -> Int { rtl ? 2 - v : v }
        if row { c.staticAlign = flip(mn); c.staticAlignY = cr } else { c.staticAlign = flip(cr); c.staticAlignY = mn }
    }
}

extension AlignKind {
    func resolved(rtl: Bool, selfRTL: Bool) -> AlignKind {
        switch self {
        case .selfStart: return selfRTL == rtl ? .start : .end
        case .selfEnd: return selfRTL == rtl ? .end : .start
        case .left: return rtl ? .end : .start
        case .right: return rtl ? .start : .end
        default: return self
        }
    }
}
