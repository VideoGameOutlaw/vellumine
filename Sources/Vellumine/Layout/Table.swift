/// Table layout: fixed and automatic column widths, spanning, collapsed borders and captions.
extension Layouter {
    struct Cell { var box: Box; var r: Int; var c: Int; var rs: Int; var cs: Int }
    final class TableGrid {
        var rows: [(row: Box, group: Box?)] = []
        var groups: [Box] = []
        var cells: [Cell] = []
        var cols: [Box?] = []
        var colCount = 0
        /// Columns in which no cell starts and which have no width of their own take no space.
        var merged: [Bool] = []
        var usedCols: Int { merged.reduce(0) { $0 + ($1 ? 0 : 1) } }
        var captions: [Box] = []
    }

    func tableGrid(_ t: Box) -> TableGrid {
        let g = TableGrid()
        var heads: [Box] = [], bodies: [Box] = [], feet: [Box] = []
        for c in t.children where !c.isOOF {
            switch c.style.display.outer {
            case .headerGroup: if heads.isEmpty { heads.append(c) } else { bodies.append(c) }
            case .footerGroup: if feet.isEmpty { feet.append(c) } else { bodies.append(c) }
            case .rowGroup: bodies.append(c)
            case .caption: g.captions.append(c)
            case .columnGroup:
                if c.children.isEmpty { for _ in 0..<c.colSpan { g.cols.append(c) } } else { for k in c.children where k.style.display.outer == .column { for _ in 0..<k.colSpan { g.cols.append(k) } } }
            default: break
            }
        }
        g.groups = heads + bodies + feet
        for grp in g.groups {
            let rows = grp.children.filter { $0.style.display.outer == .row && !$0.isOOF }
            var taken: [Int: Int] = [:]
            for (ri, row) in rows.enumerated() {
                let r = g.rows.count
                g.rows.append((row, grp))
                var c = 0
                for cell in row.children where cell.style.display.outer == .cell && !cell.isOOF {
                    while (taken[c] ?? 0) > r { c += 1 }
                    let rs = cell.rowSpan == 0 ? rows.count - ri : min(cell.rowSpan, rows.count - ri)
                    g.cells.append(Cell(box: cell, r: r, c: c, rs: max(1, rs), cs: cell.colSpan))
                    for k in c..<(c + cell.colSpan) { taken[k] = r + max(1, rs) }
                    cell.cellRow = r; cell.cellCol = c
                    c += cell.colSpan
                    g.colCount = max(g.colCount, c)
                }
            }
        }
        g.colCount = max(g.colCount, g.cols.count)
        while g.cols.count < g.colCount { g.cols.append(nil) }
        g.merged = g.cols.map { $0.map { $0.style.width.isAuto } ?? true }
        for c in g.cells { g.merged[c.c] = false }
        if t.style.tableFixed && !t.style.width.isAuto { g.merged = g.merged.map { _ in false } }
        return g
    }
    private func spacing(_ t: Box) -> (Double, Double) { t.style.inh.collapse ? (0, 0) : (t.style.inh.spacingH, t.style.inh.spacingV) }

    // MARK: Collapsed borders

    private struct Edge { var w: Double; var s: BorderStyle; var c: RGBA }
    private func better(_ a: Edge?, _ b: Edge?) -> Edge? {
        guard let a else { return b }
        guard let b else { return a }
        if a.s == .hidden { return a }
        if b.s == .hidden { return b }
        if a.s == .none && a.w == 0 { return b.s == .none ? a : b }
        if a.w != b.w { return a.w > b.w ? a : b }
        func rank(_ s: BorderStyle) -> Int { switch s { case .double: return 8; case .solid: return 7; case .dashed: return 6; case .dotted: return 5; case .ridge: return 4; case .outset: return 3; case .groove: return 2; case .inset: return 1; default: return 0 } }
        if rank(a.s) != rank(b.s) { return rank(a.s) > rank(b.s) ? a : b }
        return a
    }
    private func edge(_ b: Box, _ side: Int) -> Edge {
        let s = b.style, cur = s.inh.color
        switch side {
        case 0: return Edge(w: s.bT, s: s.bsT, c: s.bcT.get(cur))
        case 1: return Edge(w: s.bR, s: s.bsR, c: s.bcR.get(cur))
        case 2: return Edge(w: s.bB, s: s.bsB, c: s.bcB.get(cur))
        default: return Edge(w: s.bL, s: s.bsL, c: s.bcL.get(cur))
        }
    }
    /// Resolves the winning border on every grid edge and gives each cell half of it.
    private func collapse(_ t: Box, _ g: TableGrid) -> (v: [[Edge?]], h: [[Edge?]]) {
        let R = g.rows.count, C = g.colCount
        var owner = [[Int]](repeating: [Int](repeating: -1, count: C), count: R)
        for (i, c) in g.cells.enumerated() { for r in c.r..<min(R, c.r + c.rs) { for k in c.c..<min(C, c.c + c.cs) { owner[r][k] = i } } }
        var v = [[Edge?]](repeating: [Edge?](repeating: nil, count: C + 1), count: R), h = [[Edge?]](repeating: [Edge?](repeating: nil, count: C), count: R + 1)
        let rtl = t.style.inh.direction == .rtl
        let L = rtl ? 1 : 3, Rr = rtl ? 3 : 1
        for r in 0..<R { for c in 0...C {
            let a = c > 0 ? owner[r][c - 1] : -1, b = c < C ? owner[r][c] : -1
            if a >= 0 && a == b { continue }
            var e: Edge?
            if a >= 0 { e = better(e, edge(g.cells[a].box, Rr)) }
            if b >= 0 { e = better(e, edge(g.cells[b].box, L)) }
            if c == 0 { e = better(e, edge(g.rows[r].row, L)); if let q = g.rows[r].group { e = better(e, edge(q, L)) } }
            if c == C { e = better(e, edge(g.rows[r].row, Rr)); if let q = g.rows[r].group { e = better(e, edge(q, Rr)) } }
            if c > 0, let k = g.cols[c - 1] { e = better(e, edge(k, Rr)) }
            if c < C, let k = g.cols[c] { e = better(e, edge(k, L)) }
            if c == 0 { e = better(e, edge(t, L)) }
            if c == C { e = better(e, edge(t, Rr)) }
            v[r][c] = e
        } }
        for r in 0...R { for c in 0..<C {
            let a = r > 0 ? owner[r - 1][c] : -1, b = r < R ? owner[r][c] : -1
            if a >= 0 && a == b { continue }
            var e: Edge?
            if a >= 0 { e = better(e, edge(g.cells[a].box, 2)) }
            if b >= 0 { e = better(e, edge(g.cells[b].box, 0)) }
            if r > 0 { e = better(e, edge(g.rows[r - 1].row, 2)) }
            if r < R { e = better(e, edge(g.rows[r].row, 0)) }
            let ga = r > 0 ? g.rows[r - 1].group : nil, gb = r < R ? g.rows[r].group : nil
            if ga !== gb { if let ga { e = better(e, edge(ga, 2)) }; if let gb { e = better(e, edge(gb, 0)) } }
            if r == 0 { if let k = g.cols[c] { e = better(e, edge(k, 0)) }; e = better(e, edge(t, 0)) }
            if r == R { if let k = g.cols[c] { e = better(e, edge(k, 2)) }; e = better(e, edge(t, 2)) }
            h[r][c] = e
        } }
        func w(_ e: Edge?) -> Double { guard let e, e.s != .none, e.s != .hidden else { return 0 }; return e.w }
        for c in g.cells {
            let rows = c.r..<min(R, c.r + c.rs), cols = c.c..<min(C, c.c + c.cs)
            var cb = CollapsedBorders()
            let l = rows.map { w(v[$0][c.c]) }.max() ?? 0, r = rows.map { w(v[$0][cols.upperBound]) }.max() ?? 0
            cb.l = (rtl ? r : l) / 2; cb.r = (rtl ? l : r) / 2
            cb.t = (cols.map { w(h[c.r][$0]) }.max() ?? 0) / 2; cb.b = (cols.map { w(h[rows.upperBound][$0]) }.max() ?? 0) / 2
            c.box.collapsed = cb
        }
        var tb = CollapsedBorders()
        if R > 0 && C > 0 {
            // Chromium stores only the edges up to the last declared border. In a table with one row group it then takes
            // the end side from the start of the following row. Matching it gives such tables the same width.
            let open = !(0..<R).contains { w(v[$0][C]) > 0 } && g.groups.count == 1
            func endEdge(_ r: Int) -> Double { open ? (r + 1 < R ? w(v[r + 1][0]) : 0) : w(v[r][C]) }
            let l = (0..<R).map { w(v[$0][0]) }.max() ?? 0, r = (0..<R).map(endEdge).max() ?? 0
            tb.l = (rtl ? r : l) / 2; tb.r = (rtl ? l : r) / 2
            tb.t = ((0..<C).map { w(h[0][$0]) }.max() ?? 0) / 2; tb.b = ((0..<C).map { w(h[R][$0]) }.max() ?? 0) / 2
        } else { tb = CollapsedBorders(t: edge(t, 0).w / 2, r: edge(t, 1).w / 2, b: edge(t, 2).w / 2, l: edge(t, 3).w / 2) }
        t.collapsed = tb
        return (v, h)
    }

    // MARK: Column widths

    struct Col { var min = 0.0, max = 0.0, pct: Double?, pctEdges = 0.0, fixed = false }

    private func columns(_ t: Box, _ g: TableGrid, fixedLayout: Bool) -> [Col] {
        var cols = [Col](repeating: Col(), count: g.colCount)
        let (sh, _) = spacing(t)
        for (i, c) in g.cols.enumerated() {
            guard let c else { continue }
            let own = c.style.width
            if case .px(let w) = own { cols[i].fixed = true; cols[i].max = max(cols[i].max, w); if fixedLayout { cols[i].min = w } } else if case .pct(let p) = own { cols[i].pct = p }
            if case .px(let w) = c.style.minW { cols[i].min = max(cols[i].min, w); cols[i].max = max(cols[i].max, w) }
        }
        func cellSizes(_ c: Cell) -> (Double, Double, Double?, Bool) {
            let b = c.box
            setEdges(b, 0)
            var (mn, mx) = intrinsic(b)
            var pct: Double?, fixed = false
            let s = b.style
            if case .pct(let p) = s.width { pct = p } else if !s.width.isAuto, !s.width.hasPercent, let w = width(s.width, b, nil, avail: .infinity) {
                fixed = true
                mx = max(mn, w)
                if fixedLayout { mn = w; mx = w }
            }
            if !s.minW.hasPercent, let w = width(s.minW, b, nil) { mn = max(mn, w); mx = max(mx, mn) }
            if !s.maxW.hasPercent, let w = width(s.maxW, b, nil) { mx = max(mn, min(mx, w)) }
            if fixedLayout && !fixed { mn = 0; mx = 0 }
            return (mn, mx, pct, fixed)
        }
        var spanning: [(Cell, (Double, Double, Double?, Bool))] = []
        for c in g.cells where !fixedLayout || c.r == 0 {
            // In a fixed layout the column element comes before the cell.
            if fixedLayout, c.cs == 1, let k = g.cols[c.c], !k.style.width.isAuto { continue }
            let z = cellSizes(c)
            if c.cs == 1 {
                cols[c.c].min = max(cols[c.c].min, z.0)
                if z.3 {
                    if cols[c.c].fixed { cols[c.c].max = max(cols[c.c].max, z.1) } else { cols[c.c].fixed = true; cols[c.c].max = max(cols[c.c].min, z.1) }
                } else if !cols[c.c].fixed { cols[c.c].max = max(cols[c.c].max, z.1) } else { cols[c.c].max = max(cols[c.c].max, z.0) }
                if let p = z.2 {
                    cols[c.c].pct = max(cols[c.c].pct ?? 0, p)
                    if fixedLayout, !c.box.style.borderBox { cols[c.c].pctEdges = c.box.edgesW }
                }
            } else { spanning.append((c, z)) }
        }
        for i in cols.indices { cols[i].max = max(cols[i].max, cols[i].min) }
        if fixedLayout {
            for (c, z) in spanning {
                let k = Double(c.cs)
                for i in c.c..<min(cols.count, c.c + c.cs) where !cols[i].fixed && cols[i].pct == nil {
                    if z.3 { let w = max(0, z.1 - sh * (k - 1)) / k; cols[i].fixed = true; cols[i].min = w; cols[i].max = w } else if let p = z.2 { cols[i].pct = p / k }
                }
            }
            return cols
        }
        for (c, z) in spanning.sorted(by: { $0.0.cs < $1.0.cs }) {
            let r = (c.c..<min(cols.count, c.c + c.cs)).filter { !g.merged[$0] }, gaps = sh * Double(r.count - 1)
            if let p = z.2 {
                let have = r.reduce(0) { $0 + (cols[$1].pct ?? 0) }, open = r.filter { cols[$0].pct == nil }
                let left = p - have
                if left > 0, !open.isEmpty {
                    let m = open.reduce(0) { $0 + cols[$1].max }
                    for i in open { cols[i].pct = m > 0 ? left * cols[i].max / m : left / Double(open.count) }
                }
            }
            spread(&cols, r, z.0 - gaps); spreadMax(&cols, r, z.1 - gaps)
        }
        // Percentages add up to 100 at most, from the first column on.
        var left = 100.0
        for i in cols.indices { if let p = cols[i].pct { cols[i].pct = min(p, left); left -= cols[i].pct! } }
        return cols
    }
    /// Grows spanned columns to hold a spanning cell. Percentages are taken of the cell.
    private func spread(_ cols: inout [Col], _ r: [Int], _ need: Double) {
        if r.isEmpty || need <= r.reduce(0, { $0 + cols[$1].min }) { return }
        let w = shareOut(r.map { cols[$0] }, need, pctBase: nil)
        for (k, i) in r.enumerated() { cols[i].min = max(cols[i].min, w[k]); cols[i].max = max(cols[i].max, cols[i].min) }
    }
    private func spreadMax(_ cols: inout [Col], _ r: [Int], _ need: Double) {
        if r.isEmpty || need <= 0 { return }
        let w = shareOut(r.map { cols[$0] }, need, pctBase: nil)
        for (k, i) in r.enumerated() { cols[i].max = max(cols[i].max, w[k]) }
    }

    /// Distributes a width over columns: minimums, percentages, fixed, then automatic columns.
    private func shareOut(_ cols: [Col], _ total: Double, pctBase: Double?) -> [Double] {
        let n = cols.count
        if n == 0 { return [] }
        let base = pctBase ?? total
        func pw(_ c: Col) -> Double { max(c.min, base * (c.pct ?? 0) / 100) }
        let minG = cols.map(\.min)
        let minP = cols.map { $0.pct != nil ? pw($0) : $0.min }
        let minS = cols.map { $0.pct != nil ? pw($0) : $0.fixed ? $0.max : $0.min }
        let maxG = cols.map { $0.pct != nil ? pw($0) : $0.max }
        func sum(_ a: [Double]) -> Double { a.reduce(0, +) }
        func lerp(_ a: [Double], _ b: [Double]) -> [Double] {
            let sa = sum(a), sb = sum(b)
            if sb <= sa { return a }
            let k = (total - sa) / (sb - sa)
            return zip(a, b).map { $0 + ($1 - $0) * k }
        }
        if total <= sum(minG) { return minG }
        if total <= sum(minP) { return lerp(minG, minP) }
        if total <= sum(minS) { return lerp(minP, minS) }
        if total <= sum(maxG) { return lerp(minS, maxG) }
        // More than every maximum: automatic columns first.
        var w = maxG
        let extra = total - sum(maxG)
        let autos = cols.indices.filter { cols[$0].pct == nil && !cols[$0].fixed }
        if !autos.isEmpty {
            let nonEmpty = autos.filter { cols[$0].max > 0 }
            let m = autos.reduce(0) { $0 + cols[$1].max }
            if m > 0 { for i in nonEmpty { w[i] += extra * cols[i].max / m } } else { for i in autos { w[i] += extra / Double(autos.count) } }
            return w
        }
        let fixed = cols.indices.filter { cols[$0].pct == nil && cols[$0].fixed }
        if !fixed.isEmpty {
            let m = fixed.reduce(0) { $0 + cols[$1].max }
            for i in fixed { w[i] += m > 0 ? extra * cols[i].max / m : extra / Double(fixed.count) }
            return w
        }
        let m = cols.reduce(0) { $0 + ($1.pct ?? 0) }
        for i in cols.indices { w[i] += m > 0 ? extra * (cols[i].pct ?? 0) / m : extra / Double(n) }
        return w
    }

    /// Border box min and max widths of a table, with the width property applied.
    func tableIntrinsic(_ t: Box) -> (Double, Double) {
        if let c = t.cachedIntrinsic { return c }
        let g = tableGrid(t)
        if t.style.inh.collapse { _ = collapse(t, g) }
        setEdges(t, 0)
        let (sh, _) = spacing(t)
        let gaps = g.colCount > 0 ? sh * Double(g.usedCols + 1) : 0
        let cols = columns(t, g, fixedLayout: t.style.tableFixed && !t.style.width.isAuto)
        var mn = cols.reduce(0) { $0 + $1.min }, mx = cols.reduce(0) { $0 + $1.max }
        // Percentage columns can ask for a wider table.
        let pTotal = cols.reduce(0) { $0 + ($1.pct ?? 0) }
        if pTotal > 0 {
            var want = 0.0
            for c in cols { if let p = c.pct, p > 0 { want = max(want, c.max / (p / 100)) } }
            let rest = cols.filter { $0.pct == nil }.reduce(0) { $0 + $1.max }
            if rest > 0 { want = max(want, pTotal < 100 ? rest / (1 - pTotal / 100) : 1e6) }
            mx = max(mx, min(want, 1e6))
        }
        mn += gaps + t.edgesW; mx += gaps + t.edgesW
        let m = t.style
        if !m.width.hasPercent, let w = width(m.width, t, nil, avail: .infinity), !m.width.isIntrinsic { mn = max(mn, w); mx = mn }
        if !m.maxW.hasPercent, let w = width(m.maxW, t, nil) { mx = max(mn, min(mx, w)) }
        if !m.minW.hasPercent, let w = width(m.minW, t, nil) { mn = max(mn, w); mx = max(mx, mn) }
        for c in g.captions { let (a, _) = contribution(c); mn = max(mn, a); mx = max(mx, mn) }
        t.cachedIntrinsic = (mn, mx)
        return (mn, mx)
    }
    func tableWidth(_ t: Box, _ sp: Space) -> Double {
        let (mn, mx) = tableIntrinsic(t)
        setEdges(t, sp.cbW)
        if let f = sp.forceW { return max(f, mn) }
        let avail = sp.cbW - t.mL - t.mR
        var w: Double
        if let x = width(t.style.width, t, sp.cbW, avail: avail) { w = x } else { w = min(mx, avail) }
        if let m = width(t.style.maxW, t, sp.cbW) { w = min(w, m) }
        if let m = width(t.style.minW, t, sp.cbW) { w = max(w, m) }
        return max(w, mn)
    }

    // MARK: Layout

    func layoutTable(_ t: Box, _ sp: Space, _ fixed: Double?) {
        let g = tableGrid(t)
        let edges = t.style.inh.collapse ? collapse(t, g) : nil
        setEdges(t, sp.cbW)
        t.w = tableWidth(t, sp)
        let (sh, sv) = spacing(t)
        let R = g.rows.count, C = g.colCount
        let fixedLayout = t.style.tableFixed && !t.style.width.isAuto
        let inner = t.contentW - (C > 0 ? sh * Double(g.usedCols + 1) : 0)
        let cols = columns(t, g, fixedLayout: fixedLayout)
        let open = cols.indices.filter { !g.merged[$0] }
        var w = [Double](repeating: 0, count: C)
        for (k, v) in (fixedLayout ? fixedWidths(cols, inner) : shareOut(open.map { cols[$0] }, inner, pctBase: inner)).enumerated() { w[open[k]] = v }
        var x = [Double](repeating: 0, count: C + 1)
        let startEdge = t.style.inh.direction == .rtl ? t.bR + t.pR : t.bL + t.pL
        x[0] = startEdge + (C > 0 ? sh : 0)
        for i in 0..<C { x[i + 1] = x[i] + (g.merged[i] ? 0 : w[i] + sh) }
        func span(_ c: Cell) -> Double { x[min(C, c.c + c.cs)] - x[c.c] - sh }
        // Captions above.
        var y = 0.0
        func caption(_ c: Box) {
            layout(c, Space(cbW: t.w, cbH: nil))
            c.offsetParent = t
            c.x = c.mL; c.y = y + c.mT
            if c.style.mL.isAuto && c.style.mR.isAuto { c.x = max(0, (t.w - c.w) / 2) }
            y += c.h + c.mT + c.mB
            relative(c, t)
        }
        for c in g.captions where !c.style.inh.captionBottom { caption(c) }
        let captionTop = y
        // Row heights.
        var rowH = [Double](repeating: 0, count: R), rowBase = [Double](repeating: 0, count: R), rowPct = [Double?](repeating: nil, count: R), rowFixed = [Bool](repeating: false, count: R)
        var cellH: [Double] = []
        for c in g.cells {
            let b = c.box
            let m = measure(b, Space(cbW: span(c), cbH: nil, forceW: span(c), cellPass: 1))
            var h = m.1
            if let k = height(b.style.height, b, nil) { h = max(contentMin(b, span(c)), k); rowFixed[c.r] = rowFixed[c.r] || c.rs == 1 }
            cellH.append(h)
            if c.rs == 1, baselineCell(b) { rowBase[c.r] = max(rowBase[c.r], cellBaseline(b, m)) }
        }
        for (i, c) in g.cells.enumerated() where c.rs == 1 {
            let b = c.box
            if baselineCell(b) {
                let m = measure(b, Space(cbW: span(c), cbH: nil, forceW: span(c), cellPass: 1))
                // The height property sets a minimum, but only contents hang below the baseline.
                let own = b.style.height.isAuto ? cellH[i] : contentMin(b, span(c))
                rowH[c.r] = max(rowH[c.r], cellH[i], rowBase[c.r] + own - cellBaseline(b, m))
            } else { rowH[c.r] = max(rowH[c.r], cellH[i]) }
        }
        // A baseline aligned cell over several rows still needs room above its baseline in the first.
        for c in g.cells where c.rs > 1 && baselineCell(c.box) {
            let m = measure(c.box, Space(cbW: span(c), cbH: nil, forceW: span(c), cellPass: 1))
            if m.2 != nil { rowH[c.r] = max(rowH[c.r], cellBaseline(c.box, m)) }
        }
        for (r, e) in g.rows.enumerated() {
            if case .pct(let p) = e.row.style.height { rowPct[r] = p } else if let k = e.row.style.height.resolve(nil) { rowH[r] = max(rowH[r], k); rowFixed[r] = true }
        }
        for c in g.cells where c.rs == 1 { if case .pct(let p) = c.box.style.height { rowPct[c.r] = max(rowPct[c.r] ?? 0, p) } }
        for (i, c) in g.cells.enumerated().filter({ $0.element.rs > 1 }).sorted(by: { $0.element.rs < $1.element.rs }) {
            let r = c.r..<min(R, c.r + c.rs)
            let have = r.reduce(0) { $0 + rowH[$1] } + sv * Double(r.count - 1)
            if cellH[i] > have, let z = r.last(where: { q in rowH[q] == 0 && !rowFixed[q] && g.cells.contains { $0.r == q } }), z != c.r { rowH[z] += cellH[i] - have } else if cellH[i] > have, r.allSatisfy({ rowH[$0] == 0 }) { rowH[r.upperBound - 1] = cellH[i] - sv * Double(r.count - 1) } else { growRows(&rowH, Array(r), cellH[i] - have, rowFixed) }
        }
        // A taller table stretches its rows.
        var target = fixed ?? 0
        target = max(target, height(t.style.minH, t, sp.cbH) ?? 0)
        let vGaps = R > 0 ? sv * Double(R + 1) : 0
        // The height of the table includes its borders but not its captions.
        let gridH = target - t.edgesH - vGaps
        let sumH = rowH.reduce(0, +)
        // Row groups with heights.
        for grp in g.groups { if let gh = grp.style.height.resolve(nil) {
            let idx = g.rows.indices.filter { g.rows[$0].group === grp }
            let have = idx.reduce(0) { $0 + rowH[$1] } + sv * Double(max(0, idx.count - 1))
            growRows(&rowH, idx, gh - have, rowFixed)
        } }
        if gridH > sumH {
            // Percentage rows resolve first.
            for r in 0..<R { if let p = rowPct[r] { rowH[r] = max(rowH[r], min(gridH * p / 100, gridH - (rowH.reduce(0, +) - rowH[r]))) } }
            let left = gridH - rowH.reduce(0, +)
            if left > 0 {
                // Body rows take the extra height before heads and feet do.
                let body = (0..<R).filter { g.rows[$0].group?.style.display.outer == .rowGroup }
                growRows(&rowH, body.isEmpty ? Array(0..<R) : body, left, rowFixed, percent: rowPct)
            }
        }
        var ys = [Double](repeating: 0, count: R + 1)
        ys[0] = captionTop + t.bT + t.pT + (R > 0 ? sv : 0)
        for i in 0..<R { ys[i + 1] = ys[i] + rowH[i] + sv }
        // Final cell layout.
        let rtl = t.style.inh.direction == .rtl
        func vx(_ a: Double, _ ww: Double) -> Double { rtl ? t.w - a - ww : a }
        let rowX = C > 0 ? x[0] : startEdge, rowW = C > 0 ? max(0, x[C] - x[0] - sh) : 0
        for grp in g.groups {
            let idx = g.rows.indices.filter { g.rows[$0].group === grp }
            grp.offsetParent = t
            grp.x = vx(rowX, rowW); grp.w = rowW
            grp.y = idx.first.map { ys[$0] } ?? ys.last!
            grp.h = idx.last.map { ys[$0] + rowH[$0] - grp.y } ?? 0
            zeroEdges(grp)
            for r in idx {
                let row = g.rows[r].row
                zeroEdges(row)
                row.offsetParent = grp
                row.x = 0; row.w = rowW; row.y = ys[r] - grp.y; row.h = rowH[r]
                relative(row, grp)
            }
            relative(grp, t)
        }
        for c in g.cells {
            let b = c.box, row = g.rows[c.r].row, cw = span(c)
            let last = min(R, c.r + c.rs) - 1
            let ch = ys[last] + rowH[last] - ys[c.r]
            // Percentage heights inside cells resolve against the final height.
            let pass2 = hasPercentChild(b)
            if pass2 { layout(b, Space(cbW: cw, cbH: ch, forceW: cw, forceH: ch, forceHDefinite: true)) } else { layout(b, Space(cbW: cw, cbH: nil, forceW: cw, cellPass: 1)) }
            let inner = b.h
            var shift = 0.0
            switch b.style.valign {
            case .top: shift = 0
            case .middle: shift = max(0, (ch - contentOf(b, inner, cw)) / 2)
            case .bottom: shift = max(0, ch - contentOf(b, inner, cw))
            default: shift = max(0, rowBase[c.r] - cellBaseline(b, (b.w, b.h, b.baseline, b.lastBaseline)))
            }
            if pass2 { shift = 0 }
            b.offsetParent = row
            b.x = vx(x[c.c], cw) - vx(rowX, rowW); b.y = 0
            b.w = cw; b.h = ch
            b.cellShift = shift
            if shift != 0 { shiftContents(b, shift) }
            if let k = b.baseline { b.baseline = k + shift }
            b.lastSpace = nil
            relative(b, row)
        }
        for c in t.children where c.isOOF { c.staticParent = t; c.staticX = t.bL; c.staticY = captionTop + t.bT; c.staticW = t.contentW; c.staticH = 0 }
        for e in g.rows { for c in e.row.children where c.isOOF { c.staticParent = e.row; c.staticX = 0; c.staticY = 0; c.staticW = rowW } }
        let bodyH = R > 0 ? ys[R] - captionTop + t.pB + t.bB : t.edgesH
        let full = max(bodyH, target)
        t.gridTop = captionTop; t.gridHeight = full
        y = captionTop + full
        for c in g.captions where c.style.inh.captionBottom { caption(c) }
        t.h = y
        t.baseline = nil
        if R > 0 {
            let firstRow = g.cells.filter { $0.r == 0 }
            let bl = firstRow.filter { baselineCell($0.box) }.compactMap { $0.box.baseline }.max()
            t.baseline = ys[0] + (bl ?? rowH[0])
        }
        t.lastBaseline = t.baseline
        t.tableRules = []
        if let e = edges { rules(t, e, x, ys, rowH, w, vx) }
        for (i, c) in g.cols.enumerated() { if let c, i < C { zeroEdges(c); c.offsetParent = t; c.x = vx(x[i], w[i]); c.y = ys[0]; c.w = w[i]; c.h = R > 0 ? ys[R] - ys[0] - sv : 0 } }
        for grp in t.children where grp.style.display.outer == .columnGroup {
            zeroEdges(grp)
            let kids = grp.children
            if let a = kids.first, let z = kids.last { grp.x = min(a.x, z.x); grp.w = max(a.x + a.w, z.x + z.w) - grp.x; grp.y = a.y; grp.h = a.h; for k in kids { k.offsetParent = grp; k.x -= grp.x; k.y -= grp.y } }
            grp.offsetParent = t
        }
    }
    private func zeroEdges(_ b: Box) { b.bT = 0; b.bR = 0; b.bB = 0; b.bL = 0; b.pT = 0; b.pR = 0; b.pB = 0; b.pL = 0; b.mT = 0; b.mR = 0; b.mB = 0; b.mL = 0 }
    private func baselineCell(_ b: Box) -> Bool {
        switch b.style.valign { case .top, .middle, .bottom: return false; default: return true }
    }
    private func cellBaseline(_ b: Box, _ m: (Double, Double, Double?, Double?)) -> Double { m.2 ?? (b.edgesH == 0 ? m.1 : max(0, contentMin(b, m.0) - b.bB - b.pB)) }
    /// The height of a cell's contents, ignoring its height property.
    private func contentMin(_ b: Box, _ w: Double) -> Double { measure(b, Space(cbW: w, cbH: nil, forceW: w, cellPass: 9)).1 }
    private func contentOf(_ b: Box, _ h: Double, _ w: Double) -> Double { b.style.height.isAuto ? h : contentMinKeep(b, w) }
    private func contentMinKeep(_ b: Box, _ w: Double) -> Double {
        let v = contentMin(b, w)
        layout(b, Space(cbW: w, cbH: nil, forceW: w, cellPass: 1))
        return v
    }
    private func hasPercentChild(_ b: Box) -> Bool {
        func walk(_ c: Box) -> Bool {
            if c.isOOF { return false }
            if c.kind != .text, c.style.height.hasPercent || c.style.minH.hasPercent || c.style.maxH.hasPercent { return true }
            if c.kind == .block, !c.style.height.isAuto || c.style.display.inner == .flex || c.style.display.inner == .grid || c.style.display.inner == .table { return false }
            return c.children.contains(where: walk)
        }
        return b.children.contains(where: walk)
    }
    private func shiftContents(_ b: Box, _ dy: Double) {
        for i in b.lines.indices {
            b.lines[i].rect.y += dy; b.lines[i].baseline += dy
            for j in b.lines[i].frags.indices { b.lines[i].frags[j].rect.y += dy; b.lines[i].frags[j].baseline += dy }
        }
        func inl(_ c: Box) {
            for k in c.children {
                if k.isOOF { k.staticY += dy; continue }
                if k.kind == .inline { for q in k.frags.indices { k.frags[q].y += dy }; inl(k) } else if k.kind != .text && k.kind != .br { k.y += dy }
            }
        }
        inl(b)
    }
    private func growRows(_ h: inout [Double], _ r: [Int], _ extra: Double, _ fixed: [Bool], percent: [Double?] = []) {
        if extra <= 0 || r.isEmpty { return }
        let autos = r.filter { !fixed[$0] && (percent.isEmpty || percent[$0] == nil) && h[$0] > 0 }
        let pool = autos.isEmpty ? r : autos
        let nonEmpty = pool.filter { h[$0] > 0 }
        let use = nonEmpty.isEmpty ? pool : nonEmpty
        let sum = use.reduce(0) { $0 + h[$1] }
        for i in use { h[i] += sum > 0 ? extra * h[i] / sum : extra / Double(use.count) }
    }
    private func fixedWidths(_ cols: [Col], _ total: Double) -> [Double] {
        var w = cols.map { c -> Double in
            if c.fixed { return c.max }
            guard let p = c.pct else { return -1 }
            return total * p / 100 + c.pctEdges
        }
        let used = w.filter { $0 >= 0 }.reduce(0, +), autos = w.indices.filter { w[$0] < 0 }
        if !autos.isEmpty { for i in autos { w[i] = max(0, total - used) / Double(autos.count) } } else if used < total, used > 0 {
            let k = total - used
            let fx = cols.indices.filter { cols[$0].fixed && cols[$0].pct == nil }
            let pool = fx.isEmpty ? Array(cols.indices) : fx
            let s = pool.reduce(0) { $0 + w[$1] }
            for i in pool { w[i] += s > 0 ? k * w[i] / s : k / Double(pool.count) }
        }
        return w
    }
    private func rules(_ t: Box, _ e: (v: [[Edge?]], h: [[Edge?]]), _ x: [Double], _ ys: [Double], _ rowH: [Double], _ w: [Double], _ vx: (Double, Double) -> Double) {
        for (r, row) in e.v.enumerated() { for (c, k) in row.enumerated() {
            guard let k, k.s != .none, k.s != .hidden, k.w > 0 else { continue }
            let px = vx(x[c] - k.w / 2, k.w)
            t.tableRules.append(Rect4(rect: Rect(px, ys[r] - k.w / 2, k.w, rowH[r] + k.w), style: k.s, color: k.c, horizontal: false))
        } }
        for (r, row) in e.h.enumerated() { for (c, k) in row.enumerated() {
            guard let k, k.s != .none, k.s != .hidden, k.w > 0 else { continue }
            let q = Rect(vx(x[c], w[c]) - k.w / 2, ys[r] - k.w / 2, w[c] + k.w, k.w)
            // Equal neighbours become one line.
            if let l = t.tableRules.last, l.horizontal, l.rect.y == q.y, l.rect.h == q.h, l.style == k.s, l.color == k.c, abs(l.rect.right - k.w - q.x) < 0.01 || abs(q.right - k.w - l.rect.x) < 0.01 {
                t.tableRules[t.tableRules.count - 1].rect = l.rect.union(q)
            } else { t.tableRules.append(Rect4(rect: q, style: k.s, color: k.c, horizontal: true)) }
        } }
    }
}
