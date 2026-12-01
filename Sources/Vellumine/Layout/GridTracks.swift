/// One row or column track during sizing.
struct Track {
    var minFn: TrackSize, maxFn: TrackSize
    var base = 0.0, limit = Double.infinity, planned = 0.0, plannedLimit = 0.0, grown = false
    var fitLimit: Len?
    var collapsed = false

    init(_ s: TrackSize, _ avail: Double?) {
        switch s {
        case .len(let l):
            if l.hasPercent && avail == nil { minFn = .len(.auto); maxFn = .len(.auto) } else { minFn = s; maxFn = s }
        case .fr: minFn = .len(.auto); maxFn = s
        case .fit(let l): minFn = .len(.auto); maxFn = .len(.maxContent); fitLimit = l
        case .minmax(let a, let b):
            func fix(_ t: TrackSize) -> TrackSize { if case .len(let l) = t, l.hasPercent && avail == nil { return .len(.auto) }; return t }
            minFn = fix(a); maxFn = fix(b)
        }
    }
    /// An empty auto-fit track.
    mutating func collapse() { collapsed = true; minFn = .len(.zero); maxFn = .len(.zero); fitLimit = nil }
    var flex: Double? { if case .fr(let f) = maxFn { return f }; return nil }
    static func fixed(_ t: TrackSize, _ avail: Double?) -> Double? {
        if case .len(let l) = t, !l.isAuto, !l.isIntrinsic { return l.resolve(avail) }
        return nil
    }
    func isMin(_ l: Len) -> Bool { if case .len(let k) = minFn { return k == l }; return false }
    func isMax(_ l: Len) -> Bool { if case .len(let k) = maxFn { return k == l }; return false }
    var intrinsicMin: Bool { isMin(.auto) || isMin(.minContent) || isMin(.maxContent) }
    var intrinsicMax: Bool { isMax(.auto) || isMax(.minContent) || isMax(.maxContent) }
}

extension TrackSize {
    var hasPercent: Bool {
        switch self {
        case .len(let l), .fit(let l): return l.hasPercent
        case .fr: return false
        case .minmax(let a, let b): return a.hasPercent || b.hasPercent
        }
    }
}
extension TrackItem {
    var hasPercent: Bool {
        switch self {
        case .size(let s): return s.hasPercent
        case .rep(_, let l), .autoFill(let l), .autoFit(let l): return l.contains(where: \.hasPercent)
        default: return false
        }
    }
}

enum SizingMode { case normal, minContent, maxContent }

/// Contributions of one item along one axis.
struct GridContribution {
    var start: Int, span: Int
    var minimum: ([Track]) -> Double
    var minContent: () -> Double
    var maxContent: () -> Double
}

enum TrackSizer {
    static func run(_ t: inout [Track], _ items: [GridContribution], avail: Double?, gap: Double, mode: SizingMode, minAvail: Double? = nil, maxAvail: Double? = nil, stretch: Bool) {
        let n = t.count
        if n == 0 { return }
        // 11.4 Initialize.
        for i in 0..<n {
            t[i].base = Track.fixed(t[i].minFn, avail) ?? 0
            t[i].limit = Track.fixed(t[i].maxFn, avail) ?? .infinity
            if t[i].limit < t[i].base { t[i].limit = t[i].base }
            if t[i].collapsed { t[i].base = 0; t[i].limit = 0 }
        }
        // 11.5 Intrinsic sizes.
        intrinsic(&t, items, avail: avail, gap: gap, mode: mode)
        for i in 0..<n where t[i].limit == .infinity && !(t[i].flex != nil) { t[i].limit = t[i].base }
        let gaps = gap * Double(max(0, t.filter { !$0.collapsed }.count - 1))
        func sum() -> Double { t.reduce(0) { $0 + $1.base } + gaps }
        // 11.6 Maximize.
        if mode == .maxContent || avail == nil && mode == .normal {
            for i in 0..<n where t[i].flex == nil && t[i].limit.isFinite { t[i].base = t[i].limit }
        } else if mode == .normal, let a = avail {
            maximize(&t, a - sum())
        }
        // 11.7 Expand flexible tracks.
        if t.contains(where: { $0.flex != nil }) {
            var fr = 0.0
            if mode == .minContent { fr = 0 } else if let a = avail, mode == .normal { fr = findFr(t, Array(0..<n), a - gaps) } else {
                for k in t where k.flex != nil { let f = k.flex!; fr = max(fr, f > 1 ? k.base / f : k.base) }
                for it in items {
                    let r = Array(it.start..<min(n, it.start + it.span))
                    if r.contains(where: { t[$0].flex != nil }) { fr = max(fr, findFr(t, r, it.maxContent() - gap * Double(it.span - 1))) }
                }
                if let m = maxAvail, t.reduce(gaps, { $0 + max($1.base, ($1.flex ?? 0) * fr) }) > m { fr = findFr(t, Array(0..<n), m - gaps) }
                if let m = minAvail, t.reduce(gaps, { $0 + max($1.base, ($1.flex ?? 0) * fr) }) < m { fr = findFr(t, Array(0..<n), m - gaps) }
            }
            for i in 0..<n { if let f = t[i].flex { t[i].base = max(t[i].base, f * fr) } }
        }
        // 11.8 Stretch auto tracks.
        if stretch, mode == .normal {
            let free = (avail ?? minAvail ?? 0) - sum()
            let a = (0..<n).filter { t[$0].isMax(.auto) && !t[$0].collapsed && t[$0].fitLimit == nil }
            if free > 0, !a.isEmpty, avail != nil || minAvail != nil { for i in a { t[i].base += free / Double(a.count) } }
        }
    }
    private static func maximize(_ t: inout [Track], _ free0: Double) {
        var free = free0
        var open = t.indices.filter { t[$0].flex == nil && t[$0].limit > t[$0].base }
        while free > 1e-9 && !open.isEmpty {
            let each = free / Double(open.count)
            var next: [Int] = []
            for i in open {
                let d = min(each, t[i].limit - t[i].base)
                t[i].base += d; free -= d
                if t[i].limit - t[i].base > 1e-9 { next.append(i) }
            }
            if next.count == open.count { break }
            open = next
        }
    }
    private static func findFr(_ t: [Track], _ r: [Int], _ space: Double) -> Double {
        var inflexible = Set<Int>()
        while true {
            var left = space, sum = 0.0
            for i in r { if let f = t[i].flex, !inflexible.contains(i) { sum += f } else { left -= t[i].base } }
            let fr = left / max(sum, 1)
            var again = false
            for i in r { if let f = t[i].flex, !inflexible.contains(i), f * fr < t[i].base { inflexible.insert(i); again = true } }
            if !again { return max(0, fr) }
        }
    }

    private static func intrinsic(_ t: inout [Track], _ items: [GridContribution], avail: Double?, gap: Double, mode: SizingMode) {
        let n = t.count
        func flexible(_ it: GridContribution) -> Bool { (it.start..<min(n, it.start + it.span)).contains { t[$0].flex != nil } }
        let plain = items.filter { !flexible($0) }, flexItems = items.filter(flexible)
        // Single span items size their tracks directly.
        for it in plain where it.span == 1 {
            let i = it.start
            if t[i].collapsed { continue }
            if t[i].isMin(.minContent) { t[i].base = max(t[i].base, it.minContent()) } else if t[i].isMin(.maxContent) { t[i].base = max(t[i].base, it.maxContent()) } else if t[i].isMin(.auto) {
                t[i].base = max(t[i].base, mode != .maxContent ? it.minimum(t) : limited(it, t, it.maxContent(), avail, floor: it.minimum(t)))
            }
            if t[i].isMax(.minContent) { t[i].limit = max(t[i].limit == .infinity ? -1 : t[i].limit, it.minContent()) } else if t[i].isMax(.maxContent) || t[i].isMax(.auto) {
                var v = it.maxContent()
                if let f = t[i].fitLimit, let lim = f.resolve(avail) { v = min(v, max(lim, 0)) }
                t[i].limit = max(t[i].limit == .infinity ? -1 : t[i].limit, v)
            }
            if t[i].limit < t[i].base { t[i].limit = t[i].base }
        }
        let spans = Set(plain.map(\.span)).filter { $0 > 1 }.sorted()
        for s in spans { group(&t, plain.filter { $0.span == s }, avail, gap, mode, false) }
        if !flexItems.isEmpty { group(&t, flexItems, avail, gap, mode, true) }
    }
    /// A content contribution limited by the fixed maximum sizes of the spanned tracks.
    private static func limited(_ it: GridContribution, _ t: [Track], _ v: Double, _ avail: Double?, floor: Double = 0) -> Double {
        var lim = 0.0
        for i in it.start..<min(t.count, it.start + it.span) {
            if let f = t[i].fitLimit?.resolve(avail) { lim += f } else if let m = Track.fixed(t[i].maxFn, avail) { lim += m } else { lim = .infinity }
        }
        return max(floor, min(v, lim))
    }
    private static func group(_ t: inout [Track], _ items: [GridContribution], _ avail: Double?, _ gap: Double, _ mode: SizingMode, _ flex: Bool) {
        let n = t.count
        func range(_ it: GridContribution) -> [Int] { (it.start..<min(n, it.start + it.span)).filter { !t[$0].collapsed } }
        func phase(_ select: (Track) -> Bool, limits: Bool, _ value: (GridContribution) -> Double, grow: (Track) -> Bool) {
            for i in 0..<n { t[i].planned = 0 }
            for it in items {
                let r = range(it)
                let sel = r.filter { select(t[$0]) && (!flex || t[$0].flex != nil) }
                if sel.isEmpty { continue }
                let v = value(it)
                let gaps = gap * Double(max(0, r.count - 1))
                let have = r.reduce(0) { $0 + (limits ? (t[$1].limit == .infinity ? t[$1].base : t[$1].limit) : t[$1].base) } + gaps
                let extra = max(0, v - have)
                if extra <= 0 { if limits { for i in sel where t[i].limit == .infinity { t[i].planned = max(t[i].planned, 0); t[i].grown = true } }; continue }
                distribute(&t, sel, extra, limits: limits, flex: flex, grow: grow, avail)
            }
            for i in 0..<n {
                if limits {
                    if t[i].planned > 0 || t[i].grown { if t[i].limit == .infinity { t[i].limit = t[i].base + t[i].planned; t[i].plannedLimit = 1 } else { t[i].limit += t[i].planned } }
                    t[i].grown = false
                } else { t[i].base += t[i].planned }
                if t[i].limit < t[i].base { t[i].limit = t[i].base }
            }
        }
        // 1-3: minimums.
        phase({ $0.intrinsicMin }, limits: false, { it in
            switch flex ? .normal : mode {
            case .normal, .minContent: return it.minimum(t)
            case .maxContent: return limited(it, t, it.minContent(), avail, floor: it.minimum(t))
            }
        }, grow: { $0.intrinsicMax })
        phase({ $0.isMin(.minContent) || $0.isMin(.maxContent) }, limits: false, { $0.minContent() }, grow: { $0.intrinsicMax })
        if mode == .maxContent && !flex { phase({ $0.isMin(.auto) || $0.isMin(.maxContent) }, limits: false, { limited($0, t, $0.maxContent(), avail, floor: $0.minContent()) }, grow: { $0.isMax(.maxContent) || $0.isMax(.auto) }) }
        phase({ $0.isMin(.maxContent) }, limits: false, { $0.maxContent() }, grow: { $0.isMax(.maxContent) || $0.isMax(.auto) })
        if flex { return }
        // 5-6: growth limits.
        for i in 0..<n { t[i].plannedLimit = 0 }
        phase({ $0.intrinsicMax }, limits: true, { $0.minContent() }, grow: { _ in true })
        phase({ $0.isMax(.maxContent) || $0.isMax(.auto) }, limits: true, { it in
            it.maxContent()
        }, grow: { _ in true })
    }
    private static func distribute(_ t: inout [Track], _ sel: [Int], _ extra0: Double, limits: Bool, flex: Bool, grow: (Track) -> Bool, _ avail: Double?) {
        var extra = extra0, add: [Int: Double] = [:]
        for i in sel { add[i] = 0 }
        func cap(_ i: Int) -> Double {
            if limits {
                if t[i].limit == .infinity || t[i].plannedLimit == 1 {
                    if let f = t[i].fitLimit?.resolve(avail) { return max(f, t[i].base) }
                    return .infinity
                }
                return t[i].limit
            }
            if let f = t[i].fitLimit?.resolve(avail) { return min(t[i].limit, max(f, t[i].base)) }
            return t[i].limit
        }
        func size(_ i: Int) -> Double { (limits ? (t[i].limit == .infinity ? t[i].base : t[i].limit) : t[i].base) + add[i]! }
        func fill(_ list: [Int], _ limited: Bool) {
            var open = list
            while extra > 1e-9 && !open.isEmpty {
                let sumF = flex ? open.reduce(0) { $0 + (t[$1].flex ?? 0) } : 0
                let each = extra / Double(open.count), all = extra
                var next: [Int] = [], used = 0.0
                for i in open {
                    let want = flex && sumF > 0 ? all * (t[i].flex ?? 0) / max(sumF, 0.0000001) : each
                    let room = limited ? max(0, cap(i) - size(i)) : .infinity
                    let d = min(want, room)
                    add[i]! += d; used += d
                    if room - d > 1e-9 { next.append(i) }
                }
                extra -= used
                if next.count == open.count || used < 1e-12 { break }
                open = next
            }
        }
        fill(sel, true)
        if extra > 1e-9 {
            var beyond = sel.filter { grow(t[$0]) }
            if limits { beyond = beyond.filter { t[$0].fitLimit == nil } }
            if beyond.isEmpty { beyond = limits ? [] : sel }
            fill(beyond, false)
        }
        for i in sel { t[i].planned = max(t[i].planned, add[i]!); t[i].grown = true }
    }
}
