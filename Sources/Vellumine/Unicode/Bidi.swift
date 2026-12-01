enum BC: String, Sendable { case L, R, AL, EN, ES, ET, AN, CS, NSM, BN, B, S, WS, ON, LRE, RLE, LRO, RLO, PDF, LRI, RLI, FSI, PDI }

/// The Unicode bidirectional algorithm (UAX 9) over one paragraph.
enum Bidi {
    static let table = RunTable(UnicodeRuns.bidi) { BC(rawValue: $0) ?? .L }
    private static let ascii: [BC] = (0..<128).map { table[UInt32($0)] }
    static func cls(_ c: UInt32) -> BC { c < 128 ? ascii[Int(c)] : table[c] }
    static func needs(_ s: [UInt32]) -> Bool { s.contains { $0 >= 0x590 && [.R, .AL, .AN, .RLE, .RLO, .RLI, .LRE, .LRO, .LRI, .FSI].contains(cls($0)) } }

    private static let openers: [UInt32: UInt32] = [40: 41, 91: 93, 123: 125, 0xF3A: 0xF3B, 0xF3C: 0xF3D, 0x169B: 0x169C, 0x2045: 0x2046, 0x207D: 0x207E, 0x208D: 0x208E, 0x2308: 0x2309, 0x230A: 0x230B,
        0x2329: 0x232A, 0x2768: 0x2769, 0x276A: 0x276B, 0x27E6: 0x27E7, 0x27E8: 0x27E9, 0x2985: 0x2986, 0x3008: 0x3009, 0x300A: 0x300B, 0x300C: 0x300D, 0x300E: 0x300F, 0x3010: 0x3011, 0x3014: 0x3015, 0xFF08: 0xFF09, 0xFF3B: 0xFF3D, 0xFF5B: 0xFF5D]
    private static let closers: Set<UInt32> = Set(openers.values)
    static let mirrors: [UInt32: UInt32] = {
        var m: [UInt32: UInt32] = [60: 62, 62: 60, 0xAB: 0xBB, 0xBB: 0xAB, 0x2039: 0x203A, 0x203A: 0x2039]
        for (a, b) in openers { m[a] = b; m[b] = a }
        return m
    }()
    private static func canon(_ c: UInt32) -> UInt32 { c == 0x232A ? 0x3009 : c }

    /// P2 and P3: the direction of the first strong character.
    static func firstStrong(_ s: ArraySlice<UInt32>) -> Int? {
        var depth = 0
        for c in s {
            switch cls(c) {
            case .LRI, .RLI, .FSI: depth += 1
            case .PDI: depth = max(0, depth - 1)
            case .L where depth == 0: return 0
            case .R where depth == 0, .AL where depth == 0: return 1
            default: break
            }
        }
        return nil
    }

    static func levels(_ s: [UInt32], base: Int) -> [Int] { resolve(s.map(cls), s, base: base) }

    static func resolve(_ orig: [BC], _ s: [UInt32], base: Int) -> [Int] {
        let n = orig.count
        var t = orig, lv = [Int](repeating: base, count: n)
        // Isolate matching (BD9).
        var match = [Int](repeating: -1, count: n), stk: [Int] = []
        for i in 0..<n {
            if [.LRI, .RLI, .FSI].contains(orig[i]) { stk.append(i) } else if orig[i] == .PDI, let o = stk.popLast() { match[o] = i; match[i] = o }
        }
        // X1 to X8.
        var stack: [(Int, BC?, Bool)] = [(base, nil, false)]
        var overIso = 0, overEmb = 0, validIso = 0
        func nextLevel(_ rtl: Bool) -> Int { let l = stack.last!.0; return rtl ? (l + 1) | 1 : (l + 2) & ~1 }
        for i in 0..<n {
            switch orig[i] {
            case .RLE, .LRE, .RLO, .LRO:
                lv[i] = stack.last!.0
                let l = nextLevel(orig[i] == .RLE || orig[i] == .RLO)
                if l <= 125 && overIso == 0 && overEmb == 0 { stack.append((l, orig[i] == .RLO ? .R : orig[i] == .LRO ? .L : nil, false)) } else if overIso == 0 { overEmb += 1 }
                t[i] = .BN
            case .RLI, .LRI, .FSI:
                lv[i] = stack.last!.0
                if let o = stack.last!.1 { t[i] = o }
                var rtl = orig[i] == .RLI
                if orig[i] == .FSI { rtl = firstStrong(s[(i + 1)..<(match[i] >= 0 ? match[i] : n)]) == 1 }
                let l = nextLevel(rtl)
                if l <= 125 && overIso == 0 && overEmb == 0 { validIso += 1; stack.append((l, nil, true)) } else { overIso += 1 }
            case .PDI:
                if overIso > 0 { overIso -= 1 } else if validIso > 0 {
                    overEmb = 0
                    while !stack.last!.2 { stack.removeLast() }
                    stack.removeLast(); validIso -= 1
                }
                lv[i] = stack.last!.0
                if let o = stack.last!.1 { t[i] = o }
            case .PDF:
                lv[i] = stack.last!.0
                if overIso == 0 { if overEmb > 0 { overEmb -= 1 } else if !stack.last!.2 && stack.count >= 2 { stack.removeLast() } }
                t[i] = .BN
            case .B: lv[i] = base
            case .BN: lv[i] = stack.last!.0
            default:
                lv[i] = stack.last!.0
                if let o = stack.last!.1 { t[i] = o }
            }
        }
        // X10: level runs joined into isolating run sequences, ignoring BN.
        let idx = (0..<n).filter { t[$0] != .BN }
        var runs: [[Int]] = []
        for i in idx { if let l = runs.last?.last, lv[l] == lv[i] { runs[runs.count - 1].append(i) } else { runs.append([i]) } }
        var runOf: [Int: Int] = [:]
        for (k, r) in runs.enumerated() { runOf[r[0]] = k }
        for r in runs {
            if orig[r[0]] == .PDI && match[r[0]] >= 0 { continue }
            var seq = r, last = r.last!
            while [.LRI, .RLI, .FSI].contains(orig[last]), match[last] >= 0, let nx = runOf[match[last]] { seq += runs[nx]; last = runs[nx].last! }
            sequence(seq, &t, orig, lv, s, base, match)
            let level = lv[seq[0]]
            // I1 and I2.
            for i in seq {
                if level % 2 == 0 { if t[i] == .R { lv[i] = level + 1 } else if t[i] == .AN || t[i] == .EN { lv[i] = level + 2 } } else if t[i] == .L || t[i] == .EN || t[i] == .AN { lv[i] = level + 1 }
            }
        }
        // BN characters follow the level before them.
        for i in 0..<n where t[i] == .BN && [.BN, .RLE, .LRE, .RLO, .LRO, .PDF].contains(orig[i]) { lv[i] = i > 0 ? lv[i - 1] : base }
        // L1.
        var trailing = true
        for i in (0..<n).reversed() {
            switch orig[i] {
            case .B, .S: lv[i] = base; trailing = true
            case .WS, .LRI, .RLI, .FSI, .PDI, .BN, .RLE, .LRE, .RLO, .LRO, .PDF: if trailing { lv[i] = base }
            default: trailing = false
            }
        }
        return lv
    }

    private static func sequence(_ q: [Int], _ t: inout [BC], _ orig: [BC], _ lv: [Int], _ s: [UInt32], _ base: Int, _ match: [Int]) {
        let level = lv[q[0]]
        func neighbour(_ i: Int, _ step: Int) -> Int {
            var j = i + step
            while j >= 0 && j < t.count { if t[j] != .BN { return lv[j] }; j += step }
            return base
        }
        let lastI = q.last!
        let after = [.LRI, .RLI, .FSI].contains(orig[lastI]) && match[lastI] < 0 ? base : neighbour(lastI, 1)
        let sos: BC = max(level, neighbour(q[0], -1)) % 2 == 1 ? .R : .L, eos: BC = max(level, after) % 2 == 1 ? .R : .L
        let e: BC = level % 2 == 1 ? .R : .L
        let n = q.count
        var prev = sos
        for k in 0..<n { // W1
            if t[q[k]] == .NSM { t[q[k]] = k > 0 && [.LRI, .RLI, .FSI, .PDI].contains(orig[q[k - 1]]) ? .ON : prev }
            prev = t[q[k]]
        }
        var strong = sos
        for k in 0..<n { // W2, W3 deferred
            switch t[q[k]] { case .L, .R, .AL: strong = t[q[k]]; case .EN: if strong == .AL { t[q[k]] = .AN }; default: break }
        }
        for i in q where t[i] == .AL { t[i] = .R }
        if n > 2 { for k in 1..<(n - 1) { // W4
            let a = t[q[k - 1]], b = t[q[k + 1]]
            if t[q[k]] == .ES && a == .EN && b == .EN { t[q[k]] = .EN }
            if t[q[k]] == .CS && a == b && (a == .EN || a == .AN) { t[q[k]] = a }
        } }
        var k = 0
        while k < n { // W5
            if t[q[k]] == .ET {
                var j = k
                while j < n && t[q[j]] == .ET { j += 1 }
                if (k > 0 && t[q[k - 1]] == .EN) || (j < n && t[q[j]] == .EN) { for m in k..<j { t[q[m]] = .EN } }
                k = j
            } else { k += 1 }
        }
        for i in q where [.ET, .ES, .CS].contains(t[i]) { t[i] = .ON } // W6
        strong = sos
        for i in q { switch t[i] { case .L, .R: strong = t[i]; case .EN: if strong == .L { t[i] = .L }; default: break } } // W7
        // N0: bracket pairs.
        func dir(_ c: BC) -> BC? { switch c { case .L: return .L; case .R, .EN, .AN: return .R; default: return nil } }
        var open: [(UInt32, Int)] = [], pairs: [(Int, Int)] = []
        scan: for k in 0..<n where t[q[k]] == .ON {
            let c = s[q[k]]
            if let cl = openers[c] { if open.count >= 63 { break scan }; open.append((canon(cl), k)) } else if closers.contains(c) {
                if let j = open.lastIndex(where: { $0.0 == canon(c) }) { pairs.append((open[j].1, k)); open.removeSubrange(j...) }
            }
        }
        for (a, b) in pairs.sorted(by: { $0.0 < $1.0 }) {
            var foundE = false, foundO = false
            for m in (a + 1)..<b { if let d = dir(t[q[m]]) { if d == e { foundE = true } else { foundO = true } } }
            var set: BC?
            if foundE { set = e } else if foundO {
                var ctx = sos
                for m in (0..<a).reversed() { if let d = dir(t[q[m]]) { ctx = d; break } }
                set = ctx != e ? ctx : e
            }
            if let set {
                for x in [a, b] {
                    t[q[x]] = set
                    var m = x + 1
                    while m < n, orig[q[m]] == .NSM { t[q[m]] = set; m += 1 }
                }
            }
        }
        // N1 and N2.
        func neutral(_ c: BC) -> Bool { [.B, .S, .WS, .ON, .LRI, .RLI, .FSI, .PDI].contains(c) }
        k = 0
        while k < n {
            if neutral(t[q[k]]) {
                var j = k
                while j < n && neutral(t[q[j]]) { j += 1 }
                let l = k > 0 ? dir(t[q[k - 1]])! : sos, r = j < n ? dir(t[q[j]])! : eos
                for m in k..<j { t[q[m]] = l == r ? l : e }
                k = j
            } else { k += 1 }
        }
    }

    /// L2: the visual order of items with the given levels.
    static func order(_ levels: [Int]) -> [Int] {
        var o = Array(levels.indices)
        guard let hi = levels.max(), hi > 0 else { return o }
        let lo = max(1, levels.filter { $0 % 2 == 1 }.min() ?? hi + 1)
        if lo > hi { return o }
        for l in stride(from: hi, through: lo, by: -1) {
            var i = 0
            while i < o.count {
                if levels[o[i]] >= l {
                    var j = i
                    while j < o.count && levels[o[j]] >= l { j += 1 }
                    o[i..<j].reverse(); i = j
                } else { i += 1 }
            }
        }
        return o
    }
}
