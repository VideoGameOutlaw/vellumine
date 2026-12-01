/// Line breaking and line layout.
extension Layouter {
    func inlineLayout(_ b: Box, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?) {
        let placedBefore = bfc.placedAny
        let d = inlineData(b)
        prepareInline(d, w)
        b.lines = []
        for u in d.units where u.kind == .open { u.box.frags = []; u.box.offsetParent = b }
        var start = 0, first = true
        var openStack: [Box] = []
        let units = d.units
        // Boxes still open when a line starts, and those that have begun on an earlier line.
        while start < units.count {
            let end = line(b, d, bfc, x, w, ph, start, first, &openStack)
            first = first && b.lines.isEmpty
            if end <= start { break }
            start = end
        }
        for u in d.units where u.kind == .open { relativeInline(u.box, b, w) }
        for u in d.units where u.kind == .atomic { relativeInline(u.box, b, w) }
        if !b.bfcResolved && b.lines.isEmpty { return }
        orphanControl(b, bfc, placedBefore)
    }
    private func relativeInline(_ c: Box, _ cb: Box, _ w: Double) {
        c.relX = 0; c.relY = 0
        guard c.style.position == .relative else { return }
        let ch = cb.percentH
        if let l = c.style.left.resolve(w) { c.relX = l } else if let r = c.style.right.resolve(w) { c.relX = -r }
        if let t = c.style.top.resolve(ch) { c.relY = t } else if let k = c.style.bottom.resolve(ch) { c.relY = -k }
    }

    private func isVisible(_ u: InlineData.Unit) -> Bool {
        switch u.kind {
        case .char: return !u.collapsible
        case .atomic, .br: return true
        case .open, .close: return u.adv != 0 || u.box.mL != 0 || u.box.mR != 0
        default: return false
        }
    }

    /// Lays out one line starting at unit `start`. Returns the first unit of the next line.
    private func line(_ b: Box, _ d: InlineData, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?, _ start: Int, _ first: Bool, _ open: inout [Box]) -> Int {
        let units = d.units
        // A line without visible content has no height and does not stop margins from collapsing.
        var k = start, empty = true
        while k < units.count {
            if isVisible(units[k]) { empty = false; break }
            k += 1
        }
        if empty {
            for i in start..<units.count { outOfFlow(units[i], b, bfc, x, w, ph) }
            // Empty inline boxes still get a position.
            let y = (b.bfcResolved ? bfc.y + bfc.strut.sum : b.bfcY) - b.bfcY
            for i in start..<units.count where units[i].kind == .open {
                units[i].box.frags.append(Rect(x - b.bfcX, b.bfcResolved ? y : 0, 0, 0))
            }
            return units.count
        }
        resolve(bfc)
        var lineY = bfc.y
        if bfc.strut.pos != 0 || bfc.strut.neg != 0 { lineY = afterMargin(bfc); bfc.y = lineY; bfc.strut = Strut() }
        let (sa, sd) = strut(b.style)
        var minH = sa + sd
        let indent = first && b.lines.isEmpty ? b.style.inh.indent.get(w) : 0
        let floatMark = (bfc.floats.count, bfc.lastFloatTop)
        var attempt = 0
        while true {
            attempt += 1
            bfc.floats.removeLast(bfc.floats.count - floatMark.0); bfc.lastFloatTop = floatMark.1
            var (l, r) = bfc.range(lineY, minH, x, x + w)
            var pos = indent, i = start, lastBreak = -1, lastBreakFloats = (bfc.floats.count, bfc.lastFloatTop), contentSeen = false, trail = 0.0
            var deferred: [Int] = []
            var end = -1, forced = false, openAfterSpace = -1, overflowBreak = -1, overflowFloats = lastBreakFloats
            func fits(_ extra: Double) -> Bool { pos - trail + extra <= r - l + 0.005 }
            scan: while i < units.count {
                let u = units[i]
                switch u.kind {
                case .br:
                    if openAfterSpace > start, pos - trail > r - l + 0.005, contentSeen { end = lastBreak > start ? lastBreak : openAfterSpace; break scan }
                    end = i + 1; forced = true
                    while end < units.count, units[end].kind == .close { end += 1 }
                    break scan
                case .open:
                    if trail > 0, openAfterSpace < 0 { openAfterSpace = i }
                    pos += u.adv
                case .close:
                    pos += u.adv
                    if trail == 0, pos > r - l + 0.005, contentSeen, lastBreak > start { end = lastBreak; break scan }
                case .oof: break
                case .float:
                    layout(u.box, Space(cbW: w, cbH: ph, shrink: true))
                    let fw = u.box.w + u.box.mL + u.box.mR
                    let clears = u.box.style.clear != .none && bfc.clearY(u.box.style.clear) > lineY + 0.001
                    if deferred.isEmpty, !clears, fits(max(0, fw)), bfc.lastFloatTop <= lineY + 0.001 {
                        addFloat(u.box, b, bfc, lineY, x, w, ph)
                        (l, r) = bfc.range(lineY, minH, x, x + w)
                    } else { deferred.append(i) }
                case .char, .atomic:
                    if u.brk == .allowed, i > start {
                        lastBreak = i
                        while lastBreak > start, units[lastBreak - 1].kind == .open { lastBreak -= 1 }
                        lastBreakFloats = (bfc.floats.count, bfc.lastFloatTop)
                    }
                    var adv = u.adv
                    if u.kind == .atomic {
                        layout(u.box, Space(cbW: w, cbH: ph, shrink: true))
                        adv = u.box.w + u.box.mL + u.box.mR
                    } else if u.ch == 9 { adv = tab(u, pos); d.units[i].adv = adv }
                    if u.collapsible && !contentSeen { i += 1; d.units[i - 1].adv = 0; continue scan }
                    if u.collapsible, d.units[i].adv == 0 { adv = spaceAdvance(u); d.units[i].adv = adv }
                    let hang = u.space && (u.collapsible || u.box.style.inh.whiteSpace == .preWrap) && u.box.style.wraps
                    let over = pos + adv > r - l + 0.005
                    if !hang, over, contentSeen || pos > indent {
                        // Does not fit: break at the last opportunity.
                        if lastBreak > start { end = lastBreak; restore(bfc, lastBreakFloats); break scan }
                        if contentSeen, breaksAnywhere(u), overflowBreak > start { end = overflowBreak; restore(bfc, overflowFloats); break scan }
                        if max(0, r - l) < w - 0.001, lastBreak < 0, attempt < 60 {
                            // Beside floats: try lower, unless this run has a break that fits there.
                            break
                        }
                    } else if !hang, over, !contentSeen, max(0, r - l) < w - 0.001 { break }
                    if u.kind == .char, breaksAnywhere(u) { overflowBreak = i + 1; overflowFloats = (bfc.floats.count, bfc.lastFloatTop) }
                    pos += adv
                    if u.collapsible || hang { trail += adv } else if u.ch != 0xAD { trail = 0; openAfterSpace = -1 }
                    if !u.collapsible { contentSeen = true }
                }
                i += 1
            }
            if end < 0 { end = units.count }
            if end <= start { end = start + 1 }
            // A line wider than its space beside floats moves down.
            let natural = width(d.units, start, end)
            if natural > r - l - indent + 0.005, max(0, r - l) < w - 0.001, let n = bfc.nextBottom(lineY), attempt < 80 { lineY = n; continue }
            let built = build(b, d, bfc, start, end, l, r, x, lineY, w, indent, forced, open)
            if built.height > minH + 0.001 {
                let (l2, r2) = bfc.range(lineY, built.height, x, x + w)
                if l2 > l + 0.001 || r2 < r - 0.001, attempt < 80 { minH = built.height; continue }
            }
            var line = built.line
            if let f = bfc.flow {
                let q = pushPast(lineY, line.rect.h, f, bfc)
                if q > lineY + 0.01 { lineY = q; continue }
            }
            line.start = start; line.end = end
            b.lines.append(line)
            bfc.y = lineY + line.rect.h
            bfc.placedAny = true
            for u in start..<end { if d.units[u].kind == .oof { outOfFlowLine(d.units[u], b, x, w, line, u, d, start) } }
            for k in start..<end {
                if units[k].kind == .open { open.append(units[k].box) } else if units[k].kind == .close { if let q = open.lastIndex(where: { $0 === units[k].box }) { open.remove(at: q) } }
            }
            for i in deferred where i < end { addFloat(units[i].box, b, bfc, max(bfc.y, lineY + line.rect.h), x, w, ph) }
            if forced, let br = units[start..<end].last(where: { $0.kind == .br }), br.box.style.clear != .none {
                let cy = bfc.clearY(br.box.style.clear)
                if cy > bfc.y { bfc.y = cy }
            }
            return end
        }
    }
    private func restore(_ bfc: BFC, _ m: (Int, Double)) { bfc.floats.removeLast(bfc.floats.count - m.0); bfc.lastFloatTop = m.1 }
    private func spaceAdvance(_ u: InlineData.Unit) -> Double {
        let s = u.box.style, f = font(s)
        return f.advances[min(f.glyph(32), f.glyphCount - 1)] * s.inh.fontSize / f.unitsPerEm + s.inh.letterSpacing + s.inh.wordSpacing
    }
    private func tab(_ u: InlineData.Unit, _ pos: Double) -> Double {
        let s = u.box.style, f = font(s)
        let t = s.inh.tabSize * (f.advances[f.glyph(32)] * s.inh.fontSize / f.unitsPerEm + s.inh.letterSpacing + s.inh.wordSpacing)
        if t <= 0 { return 0 }
        return ((pos / t).rounded(.down) + 1) * t - pos
    }
    /// Width of a range without trailing hanging spaces.
    private func width(_ u: [InlineData.Unit], _ s: Int, _ e: Int) -> Double {
        var t = 0.0, trail = 0.0
        for i in s..<e {
            switch u[i].kind {
            case .char: t += u[i].adv; if u[i].space && (u[i].collapsible || u[i].box.style.inh.whiteSpace == .preWrap) { trail += u[i].adv } else { trail = 0 }
            case .atomic: t += u[i].box.w + u[i].box.mL + u[i].box.mR; trail = 0
            case .open, .close: t += u[i].adv
            default: break
            }
        }
        return t - trail
    }
    private func outOfFlow(_ u: InlineData.Unit, _ b: Box, _ bfc: BFC, _ x: Double, _ w: Double, _ ph: Double?) {
        if u.kind == .oof {
            let c = u.box
            c.staticParent = b; c.staticX = x - b.bfcX; c.staticW = w
            c.staticY = b.bfcResolved ? bfc.y + bfc.strut.sum - b.bfcY : b.bT + b.pT
            c.staticAlign = b.style.inh.direction == .rtl ? 2 : 0; c.staticH = 0; c.staticAlignY = 0
        } else if u.kind == .float {
            if b.bfcResolved { addFloat(u.box, b, bfc, bfc.y + bfc.strut.sum, x, w, ph) } else { bfc.pendingFloats.append((u.box, b, x, w, ph)) }
        }
    }
    private func outOfFlowLine(_ u: InlineData.Unit, _ b: Box, _ x: Double, _ w: Double, _ line: Line, _ idx: Int, _ d: InlineData, _ start: Int) {
        let c = u.box
        c.staticParent = b; c.staticAlign = 0; c.staticH = 0; c.staticAlignY = 0
        let content = d.units[start..<idx].contains { isVisible($0) }
        if c.style.display.outer == .inline || c.wasInline {
            // Where an inline box would have gone.
            var px = line.rect.x
            for k in start..<idx { switch d.units[k].kind { case .char, .open, .close: px += d.units[k].adv; case .atomic: px += d.units[k].box.w + d.units[k].box.mL + d.units[k].box.mR; default: break } }
            c.staticX = px; c.staticY = line.rect.y; c.staticW = w
        } else {
            c.staticX = x - b.bfcX; c.staticW = w
            c.staticY = content ? line.rect.bottom : line.rect.y
        }
        if b.style.inh.direction == .rtl { c.staticX = x - b.bfcX; c.staticAlign = 2 }
    }

    // MARK: One line

    private struct Node2 { var box: Box?; var parent: Int; var shift = 0.0; var ascent = 0.0, descent = 0.0; var top = Double.infinity, bottom = -Double.infinity; var aligned = 0 }

    private func build(_ b: Box, _ d: InlineData, _ bfc: BFC, _ start: Int, _ end0: Int, _ l: Double, _ r: Double, _ x: Double, _ lineY: Double, _ w: Double, _ indent: Double, _ forced: Bool, _ open: [Box]) -> (line: Line, height: Double) {
        let units = d.units
        // Trailing collapsible spaces vanish, trailing preserved ones hang.
        var hide = Set<Int>(), k = end0 - 1, hangW = 0.0
        while k >= start {
            let u = units[k]
            if u.kind == .char && u.space {
                if u.collapsible { hide.insert(k) } else if u.box.style.inh.whiteSpace == .preWrap && !forced { hangW += u.adv } else if u.box.style.inh.whiteSpace != .preWrap { break }
            } else if u.kind == .close || u.kind == .open || u.kind == .oof || u.kind == .float || u.kind == .br { } else { break }
            k -= 1
        }
        // Leading collapsible spaces.
        k = start
        while k < end0 {
            let u = units[k]
            if u.kind == .char { if u.collapsible { hide.insert(k) } else { break } } else if u.kind == .atomic { break }
            k += 1
        }
        // Vertical alignment: a tree of inline boxes with baseline shifts.
        var nodes: [Node2] = [Node2(box: nil, parent: -1)]
        (nodes[0].ascent, nodes[0].descent) = strut(b.style)
        nodes[0].top = -nodes[0].ascent; nodes[0].bottom = nodes[0].descent
        var nodeOf: [ObjectIdentifier: Int] = [:]
        func parentStyle(_ n: Int) -> ComputedStyle { nodes[n].box?.style ?? b.style }
        func shift(_ s: ComputedStyle, _ p: Int, _ asc: Double, _ desc: Double) -> (Double, Int) {
            let ps = parentStyle(p)
            switch s.valign {
            case .baseline: return (0, 0)
            case .sub: return (ps.inh.fontSize / 5 + 1, 0)
            case .super: return (-(ps.inh.fontSize / 3 + 1), 0)
            case .textTop: return (asc - metrics(ps).ascent, 3)
            case .textBottom: return (metrics(ps).descent - desc, 3)
            case .middle: return ((asc - desc) / 2 - xHeight(ps) / 2, 3)
            case .top: return (0, 1)
            case .bottom: return (0, 2)
            case .len(let v): return (-v.get(s.lineHeightPx ?? { let m = metrics(s); return m.ascent + m.descent + m.gap }()), 0)
            }
        }
        func push(_ c: Box, _ p: Int) -> Int {
            var n = Node2(box: c, parent: p)
            (n.ascent, n.descent) = strut(c.style)
            let (sh, al) = shift(c.style, p, n.ascent, n.descent)
            n.aligned = al
            n.shift = al == 0 ? nodes[p].shift + sh : 0
            n.top = -n.ascent; n.bottom = n.descent
            nodes.append(n)
            nodeOf[ObjectIdentifier(c)] = nodes.count - 1
            return nodes.count - 1
        }
        var cur = 0
        for c in open { cur = push(c, cur) }
        var atomTop: [Int: (Int, Double)] = [:], charNode: [Int: Int] = [:], aligned: [(Int, Int, Double, Int)] = []
        /// The subtree root a node aligns with.
        func root(_ n: Int) -> Int { var n = n; while n > 0 && nodes[n].aligned == 0 { n = nodes[n].parent }; return n }
        var extents: [Int: (Double, Double)] = [0: (nodes[0].top, nodes[0].bottom)]
        func include(_ n: Int, _ t: Double, _ bt: Double) { let q = root(n); let e = extents[q] ?? (.infinity, -.infinity); extents[q] = (min(e.0, t), max(e.1, bt)) }
        for n in nodes.indices where n > 0 { include(n, nodes[n].shift + nodes[n].top, nodes[n].shift + nodes[n].bottom) }
        for i in start..<end0 {
            let u = units[i]
            switch u.kind {
            case .open: cur = push(u.box, cur); include(cur, nodes[cur].shift - nodes[cur].ascent, nodes[cur].shift + nodes[cur].descent)
            case .close: if let n = nodeOf[ObjectIdentifier(u.box)] { cur = max(0, nodes[n].parent) }
            case .char, .br: charNode[i] = cur
            case .atomic:
                let c = u.box, hgt = c.h + c.mT + c.mB
                let asc = atomicBaseline(c) + c.mT, desc = hgt - asc
                let (sh, al) = shift(c.style, cur, asc, desc)
                if al == 1 || al == 2 { aligned.append((i, al, hgt, cur)) } else {
                    let t = nodes[cur].shift + sh - asc
                    atomTop[i] = (cur, t)
                    include(cur, t, t + hgt)
                }
            default: break
            }
        }
        // Text and middle alignment depend on what is inside the box, so inner boxes settle first.
        for n in nodes.indices.reversed() where n > 0 && nodes[n].aligned == 3 {
            let e = extents[n]!, p = nodes[n].parent
            let sh = shift(nodes[n].box!.style, p, -e.0, e.1).0 + nodes[p].shift
            nodes[n].shift = sh
            include(p, e.0 + sh, e.1 + sh)
        }
        var (top, bottom) = extents[0]!
        // Top and bottom aligned things extend the line away from their edge.
        var tops = 0.0, bots = 0.0
        for (n, e) in extents where n > 0 && nodes[n].aligned != 3 { if nodes[n].aligned == 1 { tops = max(tops, e.1 - e.0) } else if e.1 - e.0 > bottom - top {
            // A bottom aligned box that does not fit brings its own baseline along.
            top = min(top, e.0); bottom = max(bottom, e.1)
        } }
        for (_, al, hg, _) in aligned { if al == 1 { tops = max(tops, hg) } else { bots = max(bots, hg) } }
        if tops > bottom - top { bottom = top + tops }
        if bots > bottom - top { top = bottom - bots }
        let height = bottom - top, baseY = lineY - top
        for (n, e) in extents where n > 0 && nodes[n].aligned != 3 {
            let dy = nodes[n].aligned == 1 ? top - e.0 : bottom - e.1
            // Like Chromium, the shift of the parent moves its edge-aligned descendants too.
            let q = nodes[n].parent
            nodes[n].shift = dy + (q > 0 && (nodes[q].aligned == 0 || nodes[q].aligned == 3) ? nodes[q].shift : 0)
        }
        for n in nodes.indices where n > 0 && (nodes[n].aligned == 0 || nodes[n].aligned == 3) {
            let q = nodes[n].aligned == 3 ? root(nodes[n].parent) : root(n)
            if q > 0 { nodes[n].shift += nodes[q].shift }
        }
        for i in atomTop.keys { let (n, t) = atomTop[i]!; let q = root(n); if q > 0 { atomTop[i] = (n, t + nodes[q].shift) } }
        for (i, al, hg, n) in aligned { atomTop[i] = (0, (al == 1 ? top : bottom - hg) + (n > 0 && nodes[n].aligned != 1 && nodes[n].aligned != 2 ? nodes[n].shift : 0)) }

        // Horizontal: reorder, align and justify.
        var vis: [Int] = []
        for i in start..<end0 where units[i].kind != .float && units[i].kind != .oof && !hide.contains(i) { vis.append(i) }
        func adv(_ i: Int) -> Double { units[i].kind == .atomic ? units[i].box.w + units[i].box.mL + units[i].box.mR : units[i].kind == .br ? 0 : units[i].adv }
        let total = vis.reduce(0) { $0 + adv($1) } - hangW
        let softHyphen = softHyphenBefore(units, end0)
        let avail = r - l - indent
        let isLast = forced || end0 >= units.count || !units[end0...].contains(where: isVisible)
        let rtl = d.baseLevel == 1
        var al = b.style.inh.textAlign
        if isLast && al == .justify {
            switch b.style.inh.alignLast { case "center": al = .center; case "right": al = .right; case "left": al = .left; case "end": al = .end; case "justify": al = .justify; default: al = .start }
        } else if isLast && b.style.inh.alignLast != "auto", let k = TextAlign(rawValue: b.style.inh.alignLast) { al = k }
        var extra = 0.0, off = 0.0
        let free = avail - total
        let gaps = vis.filter { units[$0].kind == .char && (units[$0].ch == 32 || units[$0].ch == 0xA0) }.filter { $0 != vis.last }
        switch al {
        case .justify: if free > 0 && !gaps.isEmpty { extra = free / Double(gaps.count) } else if rtl { off = free }
        case .center, .internalCenter: off = free > 0 ? free / 2 : (rtl ? free : 0)
        case .right: off = max(0, free); if rtl { off = free }
        case .end: off = rtl ? 0 : max(0, free)
        case .start, .matchParent: off = rtl ? free : 0
        case .left: off = rtl && free < 0 ? free : 0
        }
        // Boxes on this line, outermost first, with the units they contain.
        struct Span { var box: Box; var depth: Int; var from: Int; var to: Int; var opens: Bool; var closes: Bool; var lo = -1; var hi = -1; var x0 = 0.0; var x1 = 0.0 }
        var spans: [Span] = [], stackIdx: [Int] = []
        for c in open { stackIdx.append(spans.count); spans.append(Span(box: c, depth: stackIdx.count, from: start, to: end0, opens: false, closes: false)) }
        for i in start..<end0 {
            if units[i].kind == .open {
                stackIdx.append(spans.count)
                spans.append(Span(box: units[i].box, depth: stackIdx.count, from: i, to: end0, opens: true, closes: false))
            } else if units[i].kind == .close, let q = stackIdx.lastIndex(where: { spans[$0].box === units[i].box }) {
                spans[stackIdx[q]].to = i; spans[stackIdx[q]].closes = true
                stackIdx.remove(at: q)
            }
        }
        // Only content is reordered. A box without content keeps its place through a stand-in.
        var content = vis.filter { units[$0].kind != .open && units[$0].kind != .close || d.hasBidi && units[$0].isolates }
        var standIns = Set<Int>()
        for sp in spans where !content.contains(where: { units[$0].kind != .open && units[$0].kind != .close && $0 >= sp.from && $0 < sp.to }) && !spans.contains(where: { $0.depth > sp.depth && $0.from >= sp.from && $0.to <= sp.to && ($0.from > sp.from || !sp.opens) }) {
            let at = sp.opens ? sp.from : sp.to == end0 ? end0 - 1 : sp.to
            standIns.insert(at)
            content.append(at)
        }
        content = Array(Set(content)).sorted()
        var order = content
        if d.hasBidi {
            var lv = content.map { units[$0].level }
            // Rule L1 at the end of the line.
            var q = lv.count - 1
            while q >= 0, units[content[q]].kind == .char && units[content[q]].space || units[content[q]].kind == .br || units[content[q]].isolates { lv[q] = d.baseLevel; q -= 1 }
            order = Bidi.order(lv).map { content[$0] }
        }
        var starts: [Int: [Int]] = [:], ends: [Int: [Int]] = [:]
        for (v, u) in order.enumerated() {
            if units[u].kind == .open || units[u].kind == .close, !standIns.contains(u) { continue }
            for k in spans.indices where u >= spans[k].from && u <= (spans[k].closes && spans[k].to == u && units[u].kind == .close ? spans[k].to : spans[k].to - 1) {
                if spans[k].lo < 0 { spans[k].lo = v }
                spans[k].hi = v
            }
        }
        for k in spans.indices where spans[k].lo >= 0 { starts[spans[k].lo, default: []].append(k); ends[spans[k].hi, default: []].append(k) }
        func leftEdge(_ s: Span) -> Bool { s.box.style.inh.direction == .rtl ? s.closes : s.opens }
        func rightEdge(_ s: Span) -> Bool { s.box.style.inh.direction == .rtl ? s.opens : s.closes }
        var px = l + off + (rtl ? -hangW : indent)
        var frags: [LineFrag] = []
        let baseline = baseY - b.bfcY, ox = b.bfcX
        var run: [Int] = [], runX = 0.0
        func flushRun() {
            guard let f = run.first, let g = run.last else { return }
            let lo = min(f, g), hi = max(f, g) + 1, c = units[f].box, m = metrics(c.style)
            let by = baseline + nodes[charNode[f]!].shift
            frags.append(LineFrag(kind: .text(start: lo, end: hi, level: units[f].level, hyphen: softHyphen && hi == (vis.last ?? -2) + 1), box: c, rect: Rect(runX - ox, by - m.ascent, px - runX, m.ascent + m.descent), baseline: by, spaceExtra: extra))
            run = []
        }
        for (v, i) in order.enumerated() {
            if let l = starts[v] {
                flushRun()
                for k in l.sorted(by: { spans[$0].depth < spans[$1].depth }) {
                    let c = spans[k].box
                    spans[k].x0 = px
                    if leftEdge(spans[k]) { spans[k].x0 = px + c.mL; px += c.mL + c.bL + c.pL }
                }
            }
            let u = units[i]
            if u.kind == .char {
                if let g = run.last, units[g].box !== u.box || units[g].level != u.level || abs(g - i) != 1 { flushRun() }
                if run.isEmpty { runX = px }
                run.append(i)
                px += u.adv + (extra > 0 && gaps.contains(i) ? extra : 0)
            } else if u.kind == .atomic {
                flushRun()
                let c = u.box, t = atomTop[i]!.1
                c.offsetParent = b
                c.x = px + c.mL - ox; c.y = baseY + t + c.mT - b.bfcY
                frags.append(LineFrag(kind: .atomic, box: c, rect: Rect(c.x, c.y, c.w, c.h)))
                px += adv(i)
            } else { flushRun() }
            if let l = ends[v] {
                flushRun()
                for k in l.sorted(by: { spans[$0].depth > spans[$1].depth }) {
                    let c = spans[k].box
                    spans[k].x1 = px
                    if rightEdge(spans[k]) { spans[k].x1 = px + c.bR + c.pR; px += c.mR + c.bR + c.pR }
                }
            }
        }
        flushRun()
        for sp in spans where sp.lo >= 0 {
            let c = sp.box, m = metrics(c.style), by = baseline + nodes[nodeOf[ObjectIdentifier(c)]!].shift
            let r = Rect(sp.x0 - ox, by - m.ascent - c.bT - c.pT, max(0, sp.x1 - sp.x0), m.ascent + m.descent + c.edgesH)
            c.frags.append(r)
            frags.append(LineFrag(kind: .box, box: c, rect: r, baseline: by, first: sp.opens, last: sp.closes))
        }
        let line = Line(rect: Rect(l + off + (rtl ? 0 : indent) - ox, lineY - b.bfcY, total, height), baseline: baseline, frags: frags, start: start, end: end0)
        return (line, height)
    }
    func softHyphenBefore(_ u: [InlineData.Unit], _ end: Int) -> Bool { end > 0 && end < u.count && u[end - 1].kind == .char && u[end - 1].ch == 0xAD }

    /// Distance from the border box top of an atomic inline to its baseline.
    func atomicBaseline(_ c: Box) -> Double {
        if c.kind == .replaced { return c.h + c.mB }
        if c.style.display.inner == .flowRoot || c.style.display.inner == .flow {
            if c.style.scrolls { return c.h + c.mB }
            return c.lastBaseline ?? c.h + c.mB
        }
        return c.baseline ?? c.h + c.mB
    }

    /// Keeps the required number of lines together at breaks.
    private func orphanControl(_ b: Box, _ bfc: BFC, _ placedBefore: Bool) {
        guard let f = bfc.flow, b.lines.count > 1 else { return }
        let o = b.style.inh.orphans, wd = b.style.inh.widows, hs = b.lines.map(\.rect.h)
        columnTallest = max(columnTallest, max(hs.prefix(o).reduce(0, +), hs.suffix(wd).reduce(0, +)))
        func page(_ i: Int) -> Int { Int(((b.lines[i].rect.y + b.bfcY - f.top + 0.01) / f.height).rounded(.down)) }
        let n = b.lines.count
        for i in 1..<n where page(i) != page(i - 1) {
            var s = i
            // Widows first, then orphans.
            if n - i < b.style.inh.widows { s = max(0, n - b.style.inh.widows) }
            if s < b.style.inh.orphans { s = 0 }
            if s == 0, !placedBefore, !f.isPage {
                // The paragraph cannot move as a whole. Breaking it where it falls is the last resort.
                if n <= o { columnShortage = min(columnShortage, b.lines[0].rect.y + b.bfcY + hs.reduce(0, +) - f.top - f.height); columnOverflow = true }
                return
            }
            if s < i && s >= 0 {
                let target = f.top + Double(page(i)) * f.height
                let dy = target - (b.lines[s].rect.y + b.bfcY)
                // A whole paragraph moves only when it fits on the next page.
                if s == 0, b.lines[n - 1].rect.bottom - b.lines[0].rect.y > f.height { return }
                let base = b.lines[s].rect.y
                var y = base + dy
                for k in s..<n { let move = y - b.lines[k].rect.y; moveLine(b, k, move); y += b.lines[k].rect.h }
                bfc.y = b.lines[n - 1].rect.bottom + b.bfcY
            }
            break
        }
    }
    private func moveLine(_ b: Box, _ k: Int, _ dy: Double) {
        b.lines[k].rect.y += dy; b.lines[k].baseline += dy
        for j in b.lines[k].frags.indices {
            let old = b.lines[k].frags[j].rect
            b.lines[k].frags[j].rect.y += dy; b.lines[k].frags[j].baseline += dy
            let c = b.lines[k].frags[j].box
            switch b.lines[k].frags[j].kind {
            case .atomic: c.y += dy
            case .box: if let q = c.frags.firstIndex(of: old) { c.frags[q].y += dy }
            default: break
            }
        }
    }
}
