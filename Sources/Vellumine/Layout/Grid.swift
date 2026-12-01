/// Grid layout: explicit grid, placement, track sizing and alignment.
extension Layouter {
    final class GridItem {
        let box: Box
        var r = 0, c = 0, rs = 1, cs = 1
        var baseline: Double?
        var shim = 0.0
        init(_ b: Box) { box = b }
    }
    struct GridAxis {
        var sizes: [TrackSize] = []
        var names: [[String]] = [[]]
        var autoFitRange: Range<Int>?
        var explicit = 0
    }
    final class GridLayout {
        var items: [GridItem] = []
        var cols: [Track] = [], rows: [Track] = []
        var colOffset = 0, rowOffset = 0
        var colAxis = GridAxis(), rowAxis = GridAxis()
    }

    private func axis(_ items: [TrackItem], _ areaCount: Int, _ avail: Double?, _ gap: Double, _ minAvail: Double?, areaNames: [(String, Int, Int)]) -> GridAxis {
        var a = GridAxis()
        func add(_ list: [TrackItem]) {
            for i in list {
                switch i {
                case .size(let s): a.sizes.append(s); a.names.append([])
                case .names(let n): a.names[a.names.count - 1] += n
                case .rep(let k, let l): for _ in 0..<k { if a.sizes.count > 1000 { return }; add(l) }
                case .autoFill(let l), .autoFit(let l):
                    var fixed = 0.0, count = 0.0
                    func size(_ s: TrackSize) -> Double {
                        switch s {
                        case .len: return Track.fixed(s, avail) ?? 0
                        case .minmax(let x, let y):
                            if let m = Track.fixed(y, avail) { return max(m, Track.fixed(x, avail) ?? 0) }
                            return Track.fixed(x, avail) ?? 0
                        case .fit(let f): return f.resolve(avail) ?? 0
                        default: return 0
                        }
                    }
                    func total(_ l: [TrackItem]) -> (Double, Double) { l.reduce((0, 0)) { if case .size(let s) = $1 { return ($0.0 + max(1, size(s)), $0.1 + 1) }; return $0 } }
                    let (rw, rn) = total(l)
                    for other in items {
                        if case .size(let s) = other { fixed += size(s); count += 1 }
                        if case .rep(let k, let ll) = other { let (w, c) = total(ll); fixed += w * Double(k); count += c * Double(k) }
                    }
                    var n = 1
                    if let av = avail {
                        let room = av - fixed - gap * max(0, count - 1) - (count > 0 ? gap : 0) + gap
                        n = max(1, Int(((room + 0.001) / (rw + gap * rn)).rounded(.down)))
                    } else if let mi = minAvail, mi > 0 {
                        let room = mi - fixed - gap * max(0, count - 1) - (count > 0 ? gap : 0) + gap
                        n = max(1, Int(((room - 0.001) / (rw + gap * rn)).rounded(.up)))
                    }
                    n = min(n, 500)
                    let st = a.sizes.count
                    for _ in 0..<n { add(l) }
                    if case .autoFit = i { a.autoFitRange = st..<a.sizes.count }
                case .subgrid: break
                }
            }
        }
        add(items)
        a.explicit = a.sizes.count
        while a.names.count < areaCount + 1 { a.names.append([]) }
        for (n, s, e) in areaNames { a.names[s].append(n + "-start"); a.names[e].append(n + "-end") }
        a.explicit = max(a.explicit, areaCount)
        return a
    }
    /// Resolves start and end lines to (start, span) with start nil for automatic placement. Lines count from zero.
    private func resolveLines(_ s: GridLine, _ e: GridLine, _ a: GridAxis) -> (Int?, Int) {
        func find(_ n: Int, _ name: String?, _ end: Bool) -> Int {
            guard let name else { return n > 0 ? n - 1 : a.explicit + 1 + n }
            if n == 0 {
                let want = name + (end ? "-end" : "-start")
                if let i = a.names.firstIndex(where: { $0.contains(want) }) { return i }
                if let i = a.names.firstIndex(where: { $0.contains(name) }) { return i }
                return a.explicit + 1
            }
            var hits: [Int] = []
            for (i, l) in a.names.enumerated() where l.contains(name) { hits.append(i) }
            if n > 0 { return n <= hits.count ? hits[n - 1] : a.explicit + (n - hits.count) }
            return -n <= hits.count ? hits[hits.count + n] : -(-n - hits.count)
        }
        func spanTo(_ from: Int, _ n: Int, _ name: String?, _ dir: Int) -> Int {
            guard let name else { return from + dir * n }
            var left = n, i = from
            while left > 0 {
                i += dir
                if i < 0 || i >= a.names.count { return i + dir * (left - 1) }
                if a.names[i].contains(name) { left -= 1 }
            }
            return i
        }
        switch (s, e) {
        case (.line(let n, let nm), .line(let m, let mm)):
            let x = find(n, nm, false), y = find(m, mm, true)
            return x < y ? (x, y - x) : x > y ? (y, x - y) : (x, 1)
        case (.line(let n, let nm), .span(let k, let sm)): let x = find(n, nm, false); return (x, max(1, spanTo(x, k, sm, 1) - x))
        case (.span(let k, let sm), .line(let n, let nm)): let y = find(n, nm, true); let x = spanTo(y, k, sm, -1); return (x, max(1, y - x))
        case (.line(let n, let nm), .auto): return (find(n, nm, false), 1)
        case (.auto, .line(let n, let nm)): return (find(n, nm, true) - 1, 1)
        case (.span(let k, let nm), _): return (nil, nm == nil ? k : 1)
        case (_, .span(let k, let nm)): return (nil, nm == nil ? k : 1)
        default: return (nil, 1)
        }
    }
    private func areaNames(_ areas: [[String]]) -> ([(String, Int, Int)], [(String, Int, Int)]) {
        var box: [String: (Int, Int, Int, Int)] = [:]
        for (r, row) in areas.enumerated() { for (c, n) in row.enumerated() where n != "." {
            if let b = box[n] { box[n] = (min(b.0, r), min(b.1, c), max(b.2, r), max(b.3, c)) } else { box[n] = (r, c, r, c) }
        } }
        let k = box.keys.sorted()
        return (k.map { ($0, box[$0]!.1, box[$0]!.3 + 1) }, k.map { ($0, box[$0]!.0, box[$0]!.2 + 1) })
    }

    func gridPrepare(_ b: Box, cw: Double?, ch: Double?, minW: Double?, minH: Double?) -> GridLayout {
        let s = b.style, g = GridLayout()
        let cg = s.colGap.get(cw ?? 0), rg = s.rowGap.get(ch ?? 0)
        let (an, rn) = areaNames(s.areas)
        g.colAxis = axis(s.gridCols, s.areas.first?.count ?? 0, cw, cg, minW, areaNames: an)
        g.rowAxis = axis(s.gridRows, s.areas.count, ch, rg, minH, areaNames: rn)
        for c in b.children where !c.isOOF { g.items.append(GridItem(c)) }
        g.items = g.items.enumerated().sorted { ($0.element.box.style.order, $0.offset) < ($1.element.box.style.order, $1.offset) }.map(\.element)
        placeItems(g, s)
        // Build tracks, implicit ones included.
        func build(_ a: GridAxis, _ lo: Int, _ hi: Int, _ auto: [TrackSize], _ avail: Double?) -> [Track] {
            (lo..<max(hi, lo)).map { i in
                if i < 0 { let k = auto.count; return Track(auto[((i % k) + k) % k], avail) }
                if i < a.sizes.count { return Track(a.sizes[i], avail) }
                return Track(auto[(i - a.sizes.count) % auto.count], avail)
            }
        }
        let cLo = min(0, g.items.map(\.c).min() ?? 0), cHi = max(g.colAxis.explicit, g.items.map { $0.c + $0.cs }.max() ?? 0)
        let rLo = min(0, g.items.map(\.r).min() ?? 0), rHi = max(g.rowAxis.explicit, g.items.map { $0.r + $0.rs }.max() ?? 0)
        g.cols = build(g.colAxis, cLo, cHi, s.autoCols, cw); g.rows = build(g.rowAxis, rLo, rHi, s.autoRows, ch)
        g.colOffset = -cLo; g.rowOffset = -rLo
        for it in g.items { it.c -= cLo; it.r -= rLo }
        if let f = g.colAxis.autoFitRange { for i in f where !g.items.contains(where: { $0.c <= i - cLo && i - cLo < $0.c + $0.cs }) { g.cols[i - cLo].collapse() } }
        if let f = g.rowAxis.autoFitRange { for i in f where !g.items.contains(where: { $0.r <= i - rLo && i - rLo < $0.r + $0.rs }) { g.rows[i - rLo].collapse() } }
        return g
    }
    private func placeItems(_ g: GridLayout, _ s: ComputedStyle) {
        let rowFlow = s.gridFlow == "row", dense = s.gridDense
        // Major is the axis that grows: rows in row flow.
        var occupied = Set<Int>()
        func key(_ ma: Int, _ mi: Int) -> Int { (ma + 5000) * 20000 + mi + 5000 }
        func free(_ ma: Int, _ mi: Int, _ ms: Int, _ ns: Int) -> Bool {
            for a in ma..<(ma + ms) { for b in mi..<(mi + ns) where occupied.contains(key(a, b)) { return false } }
            return true
        }
        func take(_ ma: Int, _ mi: Int, _ ms: Int, _ ns: Int) { for a in ma..<(ma + ms) { for b in mi..<(mi + ns) { occupied.insert(key(a, b)) } } }
        struct P { var it: GridItem; var ma: Int?; var mi: Int?; var ms: Int; var ns: Int }
        var list: [P] = []
        for it in g.items {
            let st = it.box.style
            let (c, cs) = resolveLines(st.gcs, st.gce, g.colAxis), (r, rs) = resolveLines(st.grs, st.gre, g.rowAxis)
            it.cs = min(cs, 1000); it.rs = min(rs, 1000)
            list.append(rowFlow ? P(it: it, ma: r, mi: c, ms: it.rs, ns: it.cs) : P(it: it, ma: c, mi: r, ms: it.cs, ns: it.rs))
        }
        func commit(_ p: P, _ ma: Int, _ mi: Int) {
            take(ma, mi, p.ms, p.ns)
            if rowFlow { p.it.r = ma; p.it.c = mi } else { p.it.c = ma; p.it.r = mi }
        }
        for p in list { if let a = p.ma, let b = p.mi { commit(p, a, b) } }
        var minLo = 0, minHi = rowFlow ? g.colAxis.explicit : g.rowAxis.explicit
        for p in list { if let m = p.mi { minLo = min(minLo, m); minHi = max(minHi, m + p.ns) } }
        // Items locked to a major line.
        var cursors: [Int: Int] = [:]
        for p in list where p.ma != nil && p.mi == nil {
            var m = dense ? minLo : cursors[p.ma!] ?? minLo
            while !free(p.ma!, m, p.ms, p.ns) { m += 1 }
            commit(p, p.ma!, m)
            cursors[p.ma!] = m + p.ns
            minHi = max(minHi, m + p.ns)
        }
        for p in list where p.mi == nil { minHi = max(minHi, minLo + p.ns) }
        let majLo = min(0, list.compactMap(\.ma).min() ?? 0)
        var ca = majLo, cb = minLo
        for p in list where p.ma == nil {
            if let m = p.mi {
                if dense { ca = majLo } else if m < cb { ca += 1 }
                cb = m
                while !free(ca, m, p.ms, p.ns) { ca += 1 }
                commit(p, ca, m)
            } else {
                if dense { ca = majLo; cb = minLo }
                while true {
                    if cb + p.ns > minHi { ca += 1; cb = minLo; continue }
                    if free(ca, cb, p.ms, p.ns) { break }
                    cb += 1
                }
                commit(p, ca, cb)
            }
        }
    }

    // MARK: Contributions

    private func colContribs(_ g: GridLayout, avail: Double?) -> [GridContribution] {
        g.items.map { it in
            let c = it.box
            func con() -> (Double, Double) { contribution(c) }
            return GridContribution(start: it.c, span: it.cs, minimum: { t in
                let s = c.style
                if !s.width.isAuto && !s.width.hasPercent { return con().0 }
                self.setEdges(c, 0)
                let m = (s.mL.hasPercent ? 0 : c.mL) + (s.mR.hasPercent ? 0 : c.mR)
                if !s.minW.isAuto { return max(c.edgesW, self.width(s.minW, c, nil) ?? 0) + m }
                return self.autoMinimum(c, t, it.c, it.cs, avail, con().0, scroll: s.scrolls, edges: c.edgesW + m)
            }, minContent: { con().0 }, maxContent: { con().1 })
        }
    }
    private func autoMinimum(_ c: Box, _ t: [Track], _ st: Int, _ sp: Int, _ avail: Double?, _ content: Double, scroll: Bool, edges: Double) -> Double {
        let r = t[st..<min(t.count, st + sp)]
        let anyAuto = r.contains { $0.isMin(.auto) }
        let anyFlex = r.contains { $0.flex != nil }
        if scroll || !anyAuto || (sp > 1 && anyFlex) { return edges }
        // Capped by the sum of fixed maximums.
        var lim = 0.0
        for k in r { if let m = Track.fixed(k.maxFn, avail) { lim += max(m, 0) } else { return content } }
        return max(edges, min(content, lim))
    }
    func gridIntrinsic(_ b: Box) -> (Double, Double) {
        let minC = width(b.style.minW, b, nil).map { $0 - b.edgesW }
        let g = gridPrepare(b, cw: nil, ch: nil, minW: minC, minH: nil)
        let gap = b.style.colGap.get(0)
        func total(_ mode: SizingMode) -> Double {
            var t = g.cols
            TrackSizer.run(&t, colContribs(g, avail: nil), avail: nil, gap: gap, mode: mode, stretch: false)
            return t.reduce(0) { $0 + $1.base } + gap * Double(max(0, t.filter { !$0.collapsed }.count - 1))
        }
        return (total(.minContent), total(.maxContent))
    }
    private func lineOffsets(_ t: [Track], _ gap: Double, _ start: Double, _ between: Double) -> [Double] {
        // Start offset of every track; collapsed tracks share the gutter before them.
        var o: [Double] = [], x = start
        for (i, k) in t.enumerated() {
            o.append(x)
            x += k.base
            if !k.collapsed, t[(i + 1)...].contains(where: { !$0.collapsed }) { x += gap + between }
        }
        return o
    }

    func layoutGrid(_ b: Box, _ sp: Space, _ fixed: Double?) {
        if fixed == nil, b.ratioHeight {
            b.ratioHeight = false
            layoutGrid(b, sp, nil)
            b.ratioHeight = true
            layoutGrid(b, sp, finishHeight(b, sp, content: b.contentH, fixed: nil))
            return
        }
        let s = b.style, cw = b.contentW
        let chDef = childPercentH(b, sp, fixed)
        let ch = fixed.map { max(0, $0 - b.edgesH) } ?? chDef
        let minH = height(s.minH, b, sp.cbH).map { max(0, $0 - b.edgesH) }, maxH = height(s.maxH, b, sp.cbH).map { max(0, $0 - b.edgesH) }
        b.percentH = chDef
        let g = gridPrepare(b, cw: cw, ch: ch, minW: nil, minH: minH ?? maxH)
        let cg = s.colGap.get(cw)
        var rg = s.rowGap.get(ch ?? 0)
        let rtl = s.inh.direction == .rtl
        for it in g.items { setEdges(it.box, 0) }
        TrackSizer.run(&g.cols, colContribs(g, avail: cw), avail: cw, gap: cg, mode: .normal, stretch: s.justifyContent.kind == .normal || s.justifyContent.kind == .stretch)
        func dist(_ t: [Track], _ a: Align, _ size: Double, _ gap: Double) -> [Double] {
            let n = t.filter { !$0.collapsed }.count
            let free = size - t.reduce(0) { $0 + $1.base } - gap * Double(max(0, n - 1))
            var k = a
            if k.kind == .left { k.kind = rtl && t.count == g.cols.count ? .end : .start } else if k.kind == .right { k.kind = rtl ? .start : .end }
            let (st, bt) = distribute(k, free, n, flip: false, row: true, rtl: false)
            return lineOffsets(t, gap, st, bt)
        }
        let jc = s.justifyContent
        let colX = dist(g.cols, jc, cw, cg)
        func area(_ t: [Track], _ o: [Double], _ st: Int, _ n: Int) -> (Double, Double) {
            let e = min(t.count, st + n) - 1
            return (o[st], o[e] + t[e].base - o[st])
        }
        // Item widths, then row sizing.
        var widths: [ObjectIdentifier: Double] = [:]
        for it in g.items {
            let c = it.box
            let aw = area(g.cols, colX, it.c, it.cs).1
            setEdges(c, aw)
            if let w = itemWidth(c, b, aw, nil) { widths[ObjectIdentifier(c)] = w }
        }
        func rowHeight(_ it: GridItem, _ aH: Double?) -> Double {
            let c = it.box, aw = area(g.cols, colX, it.c, it.cs).1
            setEdges(c, aw)
            let h: Double
            if c.kind == .replaced { h = replacedSize(c, Space(cbW: aw, cbH: nil, forceW: widths[ObjectIdentifier(c)])).1 } else {
                h = measure(c, Space(cbW: aw, cbH: aH, forceW: widths[ObjectIdentifier(c)], shrink: true)).1
            }
            setEdges(c, aw)
            return h + c.mT + c.mB
        }
        // Baseline shims.
        var groups: [Int: [GridItem]] = [:]
        for it in g.items where alignOf(it.box, b) == .baseline && !it.box.style.mT.isAuto && !it.box.style.mB.isAuto { groups[it.r, default: []].append(it) }
        for (_, l) in groups {
            var mx = 0.0
            for it in l {
                let c = it.box, aw = area(g.cols, colX, it.c, it.cs).1
                let m = measure(c, Space(cbW: aw, cbH: nil, forceW: widths[ObjectIdentifier(c)], shrink: true))
                setEdges(c, aw)
                it.baseline = c.mT + (m.2 ?? m.1)
                mx = max(mx, it.baseline!)
            }
            for it in l { it.shim = mx - it.baseline! }
        }
        // In the inline axis the start edges of the boxes serve as baselines.
        var lead: [Int: Double] = [:]
        for it in g.items where justifyOf(it.box, b) == .baseline && !it.box.style.mL.isAuto && !it.box.style.mR.isAuto { setEdges(it.box, 0); lead[it.c] = max(lead[it.c] ?? 0, rtl ? it.box.mR : it.box.mL) }
        let contribs = g.items.map { it in
            GridContribution(start: it.r, span: it.rs, minimum: { t in
                let c = it.box, st = c.style
                let aw = area(g.cols, colX, it.c, it.cs).1
                self.setEdges(c, aw)
                if !st.height.isAuto && !(st.height.hasPercent) { return rowHeight(it, nil) + it.shim }
                if !st.minH.isAuto { return max(c.edgesH, self.height(st.minH, c, nil) ?? 0) + c.mT + c.mB }
                return self.autoMinimum(c, t, it.r, it.rs, ch, rowHeight(it, nil) + it.shim, scroll: st.scrolls, edges: c.edgesH + c.mT + c.mB)
            }, minContent: { rowHeight(it, nil) + it.shim }, maxContent: { rowHeight(it, nil) + it.shim })
        }
        let acStretch = s.alignContent.kind == .normal || s.alignContent.kind == .stretch
        TrackSizer.run(&g.rows, contribs, avail: ch, gap: rg, mode: .normal, minAvail: minH, maxAvail: maxH, stretch: acStretch)
        func rowTotal() -> Double { g.rows.reduce(0) { $0 + $1.base } + rg * Double(max(0, g.rows.filter { !$0.collapsed }.count - 1)) }
        b.h = finishHeight(b, sp, content: rowTotal(), fixed: fixed)
        let contentH = max(0, b.h - b.edgesH)
        if ch == nil, s.gridRows.contains(where: \.hasPercent) || s.autoRows.contains(where: \.hasPercent) || s.rowGap.hasPercent {
            // Percentage rows resolve against the size the content gave.
            let g2 = gridPrepare(b, cw: cw, ch: contentH, minW: nil, minH: nil)
            for i in g.rows.indices where i < g2.rows.count { g.rows[i].minFn = g2.rows[i].minFn; g.rows[i].maxFn = g2.rows[i].maxFn }
            if s.rowGap.hasPercent { rg = s.rowGap.get(contentH) }
            TrackSizer.run(&g.rows, contribs, avail: contentH, gap: rg, mode: .normal, stretch: acStretch)
        }
        let rowY = dist(g.rows, s.alignContent, contentH, rg)
        for it in g.items {
            let c = it.box
            let (ax, aw) = area(g.cols, colX, it.c, it.cs), (ay, ah) = area(g.rows, rowY, it.r, it.rs)
            setEdges(c, aw)
            let cs = c.style
            let aK = alignOf(c, b)
            let mAutoV = cs.mT.isAuto || cs.mB.isAuto
            var h: Double?
            if let x = height(cs.height, c, ah) { h = clampH(x, c, ah) } else if (aK == .stretch || aK == .normal && c.kind != .replaced && !(aK == .normal && ratio(c) != nil)) && !mAutoV && cs.height.isAuto {
                h = clampH(max(c.edgesH, ah - c.mT - c.mB), c, ah)
            }
            let w = c.kind == .replaced && cs.width.isAuto && justifyOf(c, b) != .stretch ? nil : itemWidth(c, b, aw, h)
            layout(c, Space(cbW: aw, cbH: ah, forceW: w, forceH: h, shrink: true))
            setEdges(c, aw)
            c.offsetParent = b
            // Inline axis.
            let fx = aw - c.w - c.mL - c.mR, fy = ah - c.h - c.mT - c.mB
            var dx = 0.0, dy = 0.0
            if cs.mL.isAuto || cs.mR.isAuto {
                let f = max(0, fx)
                if cs.mL.isAuto && cs.mR.isAuto { c.mL = f / 2; c.mR = f / 2 } else if cs.mL.isAuto { c.mL = f } else { c.mR = f }
            } else {
                var k = justifyOf(c, b).resolved(rtl: rtl, selfRTL: cs.inh.direction == .rtl)
                let js = cs.justifySelf.kind == .auto ? b.style.justifyItems.safe : cs.justifySelf.safe
                if js && fx < 0 { k = .start }
                switch k { case .center: dx = fx / 2; case .end, .flexEnd, .lastBaseline: dx = fx; case .baseline: dx = (lead[it.c] ?? 0) - (rtl ? c.mR : c.mL); default: dx = 0 }
            }
            if mAutoV {
                let f = max(0, fy)
                if cs.mT.isAuto && cs.mB.isAuto { c.mT = f / 2; c.mB = f / 2 } else if cs.mT.isAuto { c.mT = f } else { c.mB = f }
            } else {
                var k = aK.resolved(rtl: false, selfRTL: false)
                let sf = cs.alignSelf.kind == .auto ? b.style.alignItems.safe : cs.alignSelf.safe
                if sf && fy < 0 { k = .start }
                switch k { case .center: dy = fy / 2; case .end, .flexEnd, .lastBaseline: dy = fy; case .baseline: dy = it.shim; default: dy = 0 }
            }
            let x0 = rtl ? cw - ax - aw : ax
            let bx = rtl ? x0 + aw - dx - c.w - c.mR : x0 + dx + c.mL
            c.x = b.bL + b.pL + bx; c.y = b.bT + b.pT + ay + dy + c.mT
            relative(c, b)
        }
        b.gridLines = (colX, g.cols.map(\.base), g.colOffset, rowY, g.rows.map(\.base), g.rowOffset, g.colAxis, g.rowAxis)
        for c in b.children where c.isOOF {
            c.staticParent = b; c.staticX = b.bL + b.pL; c.staticY = b.bT + b.pT; c.staticW = cw; c.staticH = contentH
            func m(_ k: AlignKind) -> Int { switch k { case .center: return 1; case .end, .flexEnd, .selfEnd, .right, .lastBaseline: return 2; default: return 0 } }
            let j = m(justifyOf(c, b))
            c.staticAlign = rtl ? 2 - j : j; c.staticAlignY = m(alignOf(c, b))
        }
        b.baseline = nil; b.lastBaseline = nil
        if let f = g.items.filter({ $0.r == g.items.map(\.r).min() }).sorted(by: { ($0.baseline != nil ? 0 : 1, $0.c) < ($1.baseline != nil ? 0 : 1, $1.c) }).first { b.baseline = f.box.y + (f.box.baseline ?? f.box.h) }
        if let m = g.items.map({ $0.r + $0.rs }).max(), let f = g.items.filter({ $0.r + $0.rs == m }).max(by: { $0.c < $1.c }) { b.lastBaseline = f.box.y + (f.box.lastBaseline ?? f.box.h) }
    }
    func justifyOf(_ c: Box, _ b: Box) -> AlignKind { c.style.justifySelf.kind == .auto ? b.style.justifyItems.kind : c.style.justifySelf.kind }

    /// The border box width of a grid item in an area.
    private func itemWidth(_ c: Box, _ b: Box, _ aw: Double, _ h: Double?) -> Double? {
        let s = c.style
        if s.display.inner == .table {
            if s.width.isAuto, justifyOf(c, b) == .stretch || justifyOf(c, b) == .normal, !s.mL.isAuto, !s.mR.isAuto { return max(tableIntrinsic(c).0, aw - c.mL - c.mR) }
            return nil
        }
        if let w = width(s.width, c, aw, avail: aw - c.mL - c.mR) { return clampW(w, c, aw) }
        let j = justifyOf(c, b)
        let autoM = s.mL.isAuto || s.mR.isAuto
        if c.kind == .replaced { return j == .stretch && !autoM ? clampW(max(c.edgesW, aw - c.mL - c.mR), c, aw) : nil }
        if ratio(c) != nil, j != .stretch {
            if let k = height(s.height, c, nil) ?? h, let w = widthFromHeight(k, c) { return clampW(w, c, aw) }
            if j == .normal { return clampW(shrinkWidth(c, avail: aw - c.mL - c.mR), c, aw) }
        }
        if (j == .stretch || j == .normal) && !autoM { return clampW(max(c.edgesW, aw - c.mL - c.mR), c, aw) }
        return clampW(shrinkWidth(c, avail: aw - c.mL - c.mR), c, aw)
    }
    /// The area of an absolutely positioned child, relative to the padding box.
    func gridArea(_ c: Box, _ b: Box) -> Rect? {
        guard let (cx, cw, co, ry, rh, ro, ca, ra) = b.gridLines else { return nil }
        func ax(_ s: GridLine, _ e: GridLine, _ a: GridAxis, _ o: [Double], _ z: [Double], _ off: Int, _ pad: Double, _ full: Double) -> (Double, Double) {
            func line(_ l: GridLine, _ end: Bool) -> Double? {
                guard case .line = l else { return nil }
                let (st, _) = end ? resolveLines(.auto, l, a) : resolveLines(l, .auto, a)
                guard let st else { return nil }
                let i = st + off + (end ? 1 : 0)
                if o.isEmpty { return i == 0 ? pad : nil }
                if i < 0 || i > o.count { return nil }
                if end { return i == 0 ? pad + o[0] : pad + o[i - 1] + z[i - 1] }
                return i == o.count ? pad + o[i - 1] + z[i - 1] : pad + o[i]
            }
            var x = line(s, false), y = line(e, true)
            if case .span(let k, _) = e, case .line(let n, let nm) = s, let (st, _) = Optional(resolveLines(.line(n, nm), .auto, a)), let st { let q = resolveLines(.auto, .line(st + 1 + k, nil), a).0; if let q, q + off < o.count { y = pad + o[q + off] + z[q + off] } }
            if case .span(let k, _) = s, case .line(let n, let nm) = e, let st = resolveLines(.auto, .line(n, nm), a).0, st - k + 1 + off >= 0, st - k + 1 + off < o.count { x = pad + o[st - k + 1 + off] }
            if let p = x, let q = y, p > q { swap(&x, &y) }
            return (x ?? 0, y ?? full)
        }
        let pw = b.w - b.bL - b.bR, ph = b.h - b.bT - b.bB
        let (x0, x1) = ax(c.style.gcs, c.style.gce, ca, cx, cw, co, b.style.inh.direction == .rtl ? b.pR : b.pL, pw), (y0, y1) = ax(c.style.grs, c.style.gre, ra, ry, rh, ro, b.pT, ph)
        if b.style.inh.direction == .rtl { return Rect(pw - x1, y0, max(0, x1 - x0), max(0, y1 - y0)) }
        return Rect(x0, y0, max(0, x1 - x0), max(0, y1 - y0))
    }
}
