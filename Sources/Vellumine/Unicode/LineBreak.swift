/// Range lookup for a property stored as sorted runs.
struct RunTable<V: Sendable>: Sendable {
    let starts: [UInt32], values: [V]
    init(_ text: String, _ map: (String) -> V) {
        var s: [UInt32] = [], v: [V] = []
        for e in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let kv = e.split(separator: ":")
            s.append(UInt32(kv[0], radix: 16)!); v.append(map(String(kv[1])))
        }
        starts = s; values = v
    }
    subscript(_ c: UInt32) -> V {
        var lo = 0, hi = starts.count
        while hi - lo > 1 { let m = (lo + hi) / 2; if starts[m] <= c { lo = m } else { hi = m } }
        return values[lo]
    }
}

enum LB: String, Sendable { case XX, AI, AL, B2, BA, BB, BK, CB, CJ, CL, CM, CP, CR, EB, EM, EX, GL, H2, H3, HL, HY, ID, IN, IS, JL, JT, JV, LF, NL, NS, NU, OP, PO, PR, QU, RI, SA, SG, SP, SY, WJ, ZW, ZWJ }

enum LineBreaker {
    static let table = RunTable(UnicodeRuns.lineBreak) { LB(rawValue: $0) ?? .XX }
    static let wide = RunTable(UnicodeRuns.eaw) { $0 == "F" || $0 == "W" || $0 == "H" }
    private static let ascii: [LB] = (0..<128).map { table[UInt32($0)] }
    static func cls(_ c: UInt32) -> LB { c < 128 ? ascii[Int(c)] : table[c] }

    enum Break: UInt8, Sendable { case no, allowed, mandatory }

    /// For each position i, whether a line may break before scalar i (UAX 14). Position 0 is never a break.
    static func breaks(_ s: [UInt32]) -> [Break] {
        let n = s.count
        var out = [Break](repeating: .no, count: n + 1)
        if n == 0 { return out }
        // LB1
        var c = s.map { x -> LB in
            switch cls(x) {
            case .AI, .SG, .XX, .SA: return .AL
            case .CJ: return .NS
            case let k: return k
            }
        }
        let raw = c
        // LB9 and LB10: combining marks take the class of their base.
        for i in 0..<n where c[i] == .CM || c[i] == .ZWJ {
            if i > 0 { let p = c[i - 1]; if [.BK, .CR, .LF, .NL, .SP, .ZW].contains(p) { c[i] = .AL } else { c[i] = p } } else { c[i] = .AL }
        }
        func attached(_ i: Int) -> Bool { (raw[i] == .CM || raw[i] == .ZWJ) && i > 0 && ![.BK, .CR, .LF, .NL, .SP, .ZW].contains(raw[i - 1]) }
        var ri = 0
        for i in 1..<max(1, n) {
            let a = raw[i - 1], b = raw[i]
            if c[i - 1] == .RI && !attached(i - 1) { ri += 1 } else if c[i - 1] != .RI { ri = 0 }
            if a == .BK || a == .LF || a == .NL || (a == .CR && b != .LF) { out[i] = .mandatory; continue }
            if a == .CR { continue }
            if [.BK, .CR, .LF, .NL, .SP, .ZW].contains(b) { continue }
            // LB8, LB14 to LB17 look back over spaces.
            var j = i - 1
            while j > 0 && c[j] == .SP { j -= 1 }
            let before = c[j], spaced = j < i - 1
            if raw[j] == .ZW { out[i] = .allowed; continue }
            if a == .ZWJ { continue }
            if attached(i) { continue }
            let x = c[i - 1], y = c[i]
            if y == .WJ || x == .WJ { continue }
            if x == .GL { continue }
            if y == .GL && ![.SP, .BA, .HY].contains(x) { continue }
            if [.CL, .CP, .EX, .IS, .SY].contains(y) { continue }
            if before == .OP { continue }
            if before == .QU && y == .OP { continue }
            if (before == .CL || before == .CP) && y == .NS { continue }
            if before == .B2 && y == .B2 { continue }
            if spaced || x == .SP { out[i] = .allowed; continue }
            if x == .QU || y == .QU { continue }
            if x == .CB || y == .CB { out[i] = .allowed; continue }
            if [.BA, .HY, .NS].contains(y) || x == .BB { continue }
            if i >= 2, c[i - 2] == .HL, x == .HY || x == .BA { continue }
            if x == .SY && y == .HL { continue }
            if y == .IN { continue }
            let alx = x == .AL || x == .HL, aly = y == .AL || y == .HL
            if (alx && y == .NU) || (x == .NU && aly) { continue }
            if x == .PR && [.ID, .EB, .EM].contains(y) || [.ID, .EB, .EM].contains(x) && y == .PO { continue }
            if (x == .PR || x == .PO) && aly || alx && (y == .PR || y == .PO) { continue }
            if pair25(x, y) { continue }
            if x == .JL && [.JL, .JV, .H2, .H3].contains(y) || (x == .JV || x == .H2) && (y == .JV || y == .JT) || (x == .JT || x == .H3) && y == .JT { continue }
            if [.JL, .JV, .JT, .H2, .H3].contains(x) && y == .PO || x == .PR && [.JL, .JV, .JT, .H2, .H3].contains(y) { continue }
            if alx && aly { continue }
            if x == .IS && aly { continue }
            if (alx || x == .NU) && y == .OP && !wide[s[i]] { continue }
            if x == .CP && (aly || y == .NU) && !wide[s[i - 1]] { continue }
            if x == .RI && y == .RI && ri % 2 == 1 { continue }
            if x == .EB && y == .EM { continue }
            out[i] = .allowed
        }
        out[n] = .mandatory
        return out
    }
    private static func pair25(_ x: LB, _ y: LB) -> Bool {
        switch (x, y) {
        case (.CL, .PO), (.CP, .PO), (.CL, .PR), (.CP, .PR), (.NU, .PO), (.NU, .PR), (.PO, .OP), (.PO, .NU), (.PR, .OP), (.PR, .NU), (.HY, .NU), (.IS, .NU), (.NU, .NU), (.SY, .NU): return true
        default: return false
        }
    }
}
