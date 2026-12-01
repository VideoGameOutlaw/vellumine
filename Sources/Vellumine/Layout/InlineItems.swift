/// The inline content of a block container, flattened to a list of units.
final class InlineData {
    enum Kind: UInt8 { case char, open, close, atomic, float, oof, br }
    struct Unit {
        var kind: Kind
        var box: Box
        var ch: UInt32 = 0
        var adv = 0.0
        var brk = LineBreaker.Break.no
        var level = 0
        var collapsible = false
        var space = false
        /// A collapsed space behind this one allows a break even when this one does not.
        var wrapAfter = false
        var glyph = 0
        /// An open or close unit of a box that is isolated for bidirectional text.
        var isolates: Bool { (kind == .open || kind == .close) && ["isolate", "plaintext", "isolate-override"].contains(box.style.unicodeBidi) }
    }
    var units: [Unit] = []
    var baseLevel = 0
    var hasBidi = false
}

extension Layouter {
    func metrics(_ s: ComputedStyle) -> (ascent: Double, descent: Double, gap: Double) {
        let f = font(s), k = s.inh.fontSize / f.unitsPerEm
        return ((f.ascent * k).rounded(), (f.descent * k).rounded(), f.lineGap * k)
    }
    /// Ascent and descent including half leading.
    func strut(_ s: ComputedStyle) -> (Double, Double) {
        let m = metrics(s)
        guard let lh = s.lineHeightPx else { return (m.ascent, m.descent + m.gap) }
        let up = ((lh - m.ascent - m.descent) / 2).rounded(.down)
        return (m.ascent + up, lh - m.ascent - up)
    }
    func xHeight(_ s: ComputedStyle) -> Double {
        let f = font(s)
        return (f.xHeight > 0 ? f.xHeight : f.unitsPerEm / 2) * s.inh.fontSize / f.unitsPerEm
    }

    func inlineData(_ b: Box) -> InlineData {
        if let d = b.inline { return d }
        let d = InlineData()
        var units: [InlineData.Unit] = []
        // Collapse white space while flattening.
        var lastSpace = -1, atStart = true
        func add(_ c: Box) {
            if c.isOOF { units.append(.init(kind: .oof, box: c)); return }
            if c.isFloat { units.append(.init(kind: .float, box: c)); return }
            switch c.kind {
            case .text: text(c)
            case .br: units.append(.init(kind: .br, box: c)); lastSpace = -1; atStart = true
            case .inline:
                units.append(.init(kind: .open, box: c))
                for k in c.children { add(k) }
                units.append(.init(kind: .close, box: c))
            default:
                units.append(.init(kind: .atomic, box: c, ch: 0xFFFC)); lastSpace = -1; atStart = false
            }
        }
        func text(_ c: Box) {
            let s = c.style
            if s.preserves || s.inh.whiteSpace == .preLine {
                let pre = s.preserves
                for ch in c.text {
                    if ch == 10 {
                        if !pre, lastSpace >= 0, units[lastSpace].box.style.inh.whiteSpace == .preLine || units[lastSpace].collapsible { units.remove(at: lastSpace) }
                        units.append(.init(kind: .br, box: c, ch: 10)); lastSpace = -1; atStart = true
                    } else if !pre && (ch == 32 || ch == 9 || ch == 13 || ch == 12) {
                        if lastSpace >= 0 || atStart { if lastSpace >= 0, s.wraps { units[lastSpace].wrapAfter = true }; continue }
                        units.append(.init(kind: .char, box: c, ch: 32, collapsible: true, space: true)); lastSpace = units.count - 1
                    } else {
                        units.append(.init(kind: .char, box: c, ch: ch == 13 || ch == 12 ? 32 : ch, space: ch == 32 || ch == 9))
                        lastSpace = -1; atStart = false
                    }
                }
                return
            }
            for ch in c.text {
                if ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 12 {
                    if lastSpace >= 0 || atStart { if lastSpace >= 0, s.wraps { units[lastSpace].wrapAfter = true }; continue }
                    units.append(.init(kind: .char, box: c, ch: 32, collapsible: true, space: true)); lastSpace = units.count - 1
                } else { units.append(.init(kind: .char, box: c, ch: ch)); lastSpace = -1; atStart = false }
            }
        }
        for c in b.children { add(c) }
        // A collapsible space at the very end goes away.
        if lastSpace >= 0 { units.remove(at: lastSpace) }
        // Shape.
        var prev = -1, prevBox: Box?
        for i in units.indices where units[i].kind == .char {
            let s = units[i].box.style, f = font(s), k = s.inh.fontSize / f.unitsPerEm
            let g = f.glyph(units[i].ch)
            units[i].glyph = g
            if units[i].ch == 9 {
                units[i].adv = f.advances[f.glyph(32)] * k
            } else if isInvisible(units[i].ch) { units[i].adv = 0 } else {
                units[i].adv = f.advances[min(g, f.glyphCount - 1)] * k + s.inh.letterSpacing
                if units[i].ch == 32 || units[i].ch == 0xA0 { units[i].adv += s.inh.wordSpacing }
                if prev >= 0, let pb = prevBox, pb.style.inh.fontSize == s.inh.fontSize, s.inh.letterSpacing == 0 {
                    let kr = f.kerning(units[prev].glyph, g)
                    if kr != 0 { units[prev].adv += kr * k }
                }
            }
            prev = i; prevBox = units[i].box
        }
        breaks(&units)
        d.baseLevel = b.style.inh.direction == .rtl ? 1 : 0
        bidi(&units, d, b)
        d.units = units
        b.inline = d
        return d
    }
    func isInvisible(_ c: UInt32) -> Bool {
        (c >= 0x200B && c <= 0x200F) || (c >= 0x202A && c <= 0x202E) || (c >= 0x2060 && c <= 0x206F) || c == 0xFEFF || (c < 32 && c != 9) || c == 0xAD
    }
    private func breaks(_ units: inout [InlineData.Unit]) {
        var text: [UInt32] = [], map: [Int] = []
        func flush() {
            let br = LineBreaker.breaks(text)
            for (k, i) in map.enumerated() where k > 0 {
                var v = br[k]
                let a = units[map[k - 1]], u = units[i]
                let st = u.kind == .char ? u.box.style : u.box.parent!.style
                if a.kind == .char && u.kind == .char {
                    let wb = u.box.style.inh.wordBreak
                    if wb == "break-all", v == .no, !u.space, !a.space, wordy(a.ch), wordy(u.ch) { v = .allowed }
                    if wb == "keep-all", v == .allowed, wordy(a.ch), wordy(u.ch) { v = .no }
                    if u.box.style.inh.lineBreak == "anywhere", v == .no { v = .allowed }
                    // Preserved break-spaces allow a break after each space.
                    if a.space, u.space, a.box.style.inh.whiteSpace == .breakSpaces { v = .allowed }
                }
                if v == .allowed, u.ch == 0xFFFC || a.ch == 0xFFFC {
                    // A no-break space glues to neighbouring objects.
                    if u.ch == 0xA0 || a.ch == 0xA0 { v = .no }
                }
                if v == .allowed {
                    // The nearest common ancestor decides whether lines may wrap here.
                    // After a space, the element that holds the space does.
                    let wrap = a.kind == .char && a.space ? a.box.style.wraps || a.wrapAfter : commonWraps(a.box, u.box, st)
                    if !wrap { v = .no }
                }
                if v == .mandatory { v = .allowed }
                units[i].brk = v
            }
            text = []; map = []
        }
        for i in units.indices {
            switch units[i].kind {
            case .char: text.append(units[i].ch); map.append(i)
            case .atomic: text.append(0xFFFC); map.append(i)
            case .br: flush()
            default: break
            }
        }
        flush()
    }
    private func wordy(_ c: UInt32) -> Bool {
        switch LineBreaker.cls(c) { case .AL, .HL, .NU, .ID, .AI, .SA, .XX, .H2, .H3, .CM, .EB, .EM: return true; default: return false }
    }
    private func commonWraps(_ a: Box, _ b: Box, _ st: ComputedStyle) -> Bool {
        if a === b { return a.kind == .text ? a.style.wraps : st.wraps }
        var anc: [ObjectIdentifier] = []
        var p = a.parent
        while let x = p { anc.append(ObjectIdentifier(x)); if !(x.kind == .inline) { break }; p = x.parent }
        p = b.parent
        while let x = p { if anc.contains(ObjectIdentifier(x)) { return x.style.wraps }; p = x.parent }
        return st.wraps
    }
    private func bidi(_ units: inout [InlineData.Unit], _ d: InlineData, _ b: Box) {
        var any = d.baseLevel == 1
        for u in units {
            if u.kind == .char && u.ch >= 0x590, [.R, .AL, .AN, .RLE, .RLO, .RLI].contains(Bidi.cls(u.ch)) { any = true; break }
            if u.kind == .open, u.box.style.unicodeBidi != "normal" { any = true; break }
        }
        d.hasBidi = any
        guard any else { return }
        var text: [UInt32] = [], map: [Int] = []
        func flush() {
            var base = d.baseLevel
            if b.style.unicodeBidi == "plaintext" { base = Bidi.firstStrong(text[...]) ?? base }
            let lv = Bidi.levels(text, base: base)
            for (k, i) in map.enumerated() where i >= 0 { units[i].level = lv[k] }
            text = []; map = []
        }
        func ctl(_ c: UInt32, _ unit: Int = -1) { text.append(c); map.append(unit) }
        for i in units.indices {
            let u = units[i]
            switch u.kind {
            case .char: text.append(u.ch); map.append(i)
            case .atomic: text.append(0xFFFC); map.append(i)
            case .br: flush(); units[i].level = d.baseLevel
            case .open, .close:
                let rtl = u.box.style.inh.direction == .rtl, open = u.kind == .open
                switch u.box.style.unicodeBidi {
                case "isolate": ctl(open ? (rtl ? 0x2067 : 0x2066) : 0x2069, i)
                case "plaintext": ctl(open ? 0x2068 : 0x2069, i)
                case "embed": ctl(open ? (rtl ? 0x202B : 0x202A) : 0x202C)
                case "bidi-override": ctl(open ? (rtl ? 0x202E : 0x202D) : 0x202C)
                case "isolate-override": if open { ctl(rtl ? 0x2067 : 0x2066, i); ctl(rtl ? 0x202E : 0x202D) } else { ctl(0x202C); ctl(0x2069, i) }
                default: break
                }
            default: break
            }
        }
        flush()
        // Boxes take the level of the content next to them.
        for i in units.indices.reversed() where (units[i].kind == .open && !units[i].isolates) || units[i].kind == .float || units[i].kind == .oof { units[i].level = i + 1 < units.count ? units[i + 1].level : d.baseLevel }
        for i in units.indices where units[i].kind == .close && !units[i].isolates { units[i].level = i > 0 ? units[i - 1].level : d.baseLevel }
    }

    /// Set the edges of inline boxes, which add to line widths.
    func prepareInline(_ d: InlineData, _ cbW: Double) {
        for i in d.units.indices {
            let b = d.units[i].box
            switch d.units[i].kind {
            case .open:
                setEdges(b, cbW)
                if b.contPrev { b.mL = 0; b.bL = 0; b.pL = 0 }
                if b.contNext { b.mR = 0; b.bR = 0; b.pR = 0 }
                let rtl = b.style.inh.direction == .rtl
                if rtl, b.contPrev || b.contNext {
                    setEdges(b, cbW)
                    if b.contPrev { b.mR = 0; b.bR = 0; b.pR = 0 }
                    if b.contNext { b.mL = 0; b.bL = 0; b.pL = 0 }
                }
                d.units[i].adv = rtl ? b.mR + b.bR + b.pR : b.mL + b.bL + b.pL
            case .close: d.units[i].adv = b.style.inh.direction == .rtl ? b.mL + b.bL + b.pL : b.mR + b.bR + b.pR
            default: break
            }
        }
    }

    /// Min and max content widths of inline content.
    func inlineIntrinsic(_ b: Box) -> (Double, Double) {
        let d = inlineData(b)
        prepareInline(d, 0)
        let ind = b.style.inh.indent.resolve(nil) ?? 0
        var mn = 0.0, mx = 0.0, line = ind, word = ind, trail = 0.0, wTrail = 0.0, fl = 0.0, fr = 0.0
        func endWord() { mn = max(mn, word - wTrail); word = 0; wTrail = 0 }
        func endLine() { endWord(); mx = max(mx, line - trail + fl + fr); line = 0; trail = 0; fl = 0; fr = 0 }
        var pendingOpen = 0.0
        for (i, u) in d.units.enumerated() {
            switch u.kind {
            case .char:
                if u.brk == .allowed {
                    let o = pendingOpen
                    word -= o
                    endWord()
                    word = o
                } else if !u.space || u.box.style.inh.whiteSpace == .breakSpaces, anywhere(u), i > 0, d.units[i - 1].kind == .char { endWord() }
                if u.ch == 0xAD { break }
                word += u.adv; line += u.adv
                if u.space && (u.collapsible || u.box.style.inh.whiteSpace == .preWrap) { trail = u.collapsible ? trail + u.adv : 0; wTrail += u.adv } else { trail = 0; wTrail = 0 }
                pendingOpen = 0
            case .open: word += u.adv; line += u.adv; pendingOpen += u.adv
            case .close: word += u.adv; line += u.adv
            case .atomic:
                let (a, z) = contribution(u.box)
                if u.brk == .allowed { let o = pendingOpen; word -= o; endWord(); word = o }
                word += a; line += z; trail = 0; wTrail = 0; pendingOpen = 0
            case .float:
                let (a, z) = contribution(u.box)
                mn = max(mn, a)
                if u.box.style.clear != .none { mx = max(mx, line - trail + fl + fr); if u.box.style.clear != .right { fl = 0 }; if u.box.style.clear != .left { fr = 0 } }
                if u.box.style.float == .left { fl += max(0, z) } else { fr += max(0, z) }
            case .br: endLine()
            case .oof: break
            }
        }
        endLine()
        return (mn, max(mn, mx))
    }
    func anywhere(_ u: InlineData.Unit) -> Bool { u.kind == .char && u.box.style.wraps && (u.box.style.inh.overflowWrap == "anywhere" || u.box.style.inh.wordBreak == "break-word") }
    func breaksAnywhere(_ u: InlineData.Unit) -> Bool { u.kind == .char && u.box.style.wraps && (u.box.style.inh.overflowWrap != "normal" || u.box.style.inh.wordBreak == "break-word") }
}
