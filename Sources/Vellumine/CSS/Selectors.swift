indirect enum Simple: Sendable {
    case type(String), universal, id(String), cls(String)
    case attr(String, op: String, value: String, ci: Bool)
    case isList([Selector], zero: Bool), not([Selector]), has([Selector])
    case nth(a: Int, b: Int, last: Bool, of: [Selector]?, type: Bool)
    case root, empty, scope, never, link
    case onlyChild, onlyType
}
enum Combinator: Sendable { case descendant, child, next, later }

struct Compound: Sendable { var simples: [Simple]; var combinator: Combinator }

struct Selector: Sendable {
    /// Compounds from left to right. Each combinator joins a compound to the one on its left.
    var parts: [Compound]
    var pseudo: String?
    var spec: (Int, Int, Int) = (0, 0, 0)

    static func parseList(_ cvs: [CV], nesting: [Selector]? = nil, relative: Bool = false, forgiving: Bool = false, depth: Int = 0) -> [Selector]? {
        if depth > 24 { return nil }
        var out: [Selector] = []
        for part in splitCommas(cvs) {
            if let s = parse(part, nesting: nesting, relative: relative, depth: depth) { out.append(s) } else if !forgiving { return nil }
        }
        return out
    }

    private static func parse(_ c: [CV], nesting: [Selector]?, relative: Bool, depth: Int) -> Selector? {
        var sel = Selector(parts: [], pseudo: nil)
        var i = 0, comb = Combinator.descendant, sawAmp = false, cur: [Simple] = [], started = false
        func flush() { if !cur.isEmpty { sel.parts.append(Compound(simples: cur, combinator: comb)); cur = [] } }
        func combinator(_ v: CV) -> Combinator? { v.isDelim(">") ? .child : v.isDelim("+") ? .next : v.isDelim("~") ? .later : nil }
        if c.isEmpty { return nil }
        if let k = combinator(c[0]) {
            guard relative || nesting != nil else { return nil }
            cur = relative ? [.scope] : [.isList(nesting!, zero: false)]
            if !relative { sawAmp = true }
            flush()
            comb = k; i = 1; started = true
            while i < c.count, c[i].isWS { i += 1 }
        } else if relative { cur = [.scope]; flush() }
        while i < c.count {
            switch c[i] {
            case .ws:
                while i < c.count, c[i].isWS { i += 1 }
                if i >= c.count { break }
                if let k = combinator(c[i]) {
                    if cur.isEmpty { return nil }
                    flush(); comb = k; i += 1
                    while i < c.count, c[i].isWS { i += 1 }
                    if i >= c.count { return nil }
                } else { if cur.isEmpty { return nil }; flush(); comb = .descendant }
                continue
            case .delim where combinator(c[i]) != nil:
                let k = combinator(c[i])!
                if cur.isEmpty { return nil }
                flush(); comb = k; i += 1
                while i < c.count, c[i].isWS { i += 1 }
                if i >= c.count { return nil }
                continue
            case .ident(let n):
                if !cur.isEmpty { return nil }
                cur.append(.type(n.asciiLower)); sel.spec.2 += 1
            case .delim(42): if !cur.isEmpty { return nil }; cur.append(.universal)
            case .delim(38):
                sawAmp = true
                if let nesting { cur.append(.isList(nesting, zero: false)); sel.addMax(nesting) } else { cur.append(.scope) }
            case .hash(let h, let id): guard id else { return nil }; cur.append(.id(h)); sel.spec.0 += 1
            case .delim(46):
                i += 1
                guard i < c.count, case .ident(let k) = c[i] else { return nil }
                cur.append(.cls(k)); sel.spec.1 += 1
            case .block(91, let b):
                guard let a = attr(b) else { return nil }
                cur.append(a); sel.spec.1 += 1
            case .colon:
                i += 1
                guard i < c.count else { return nil }
                if case .colon = c[i] {
                    i += 1
                    guard i < c.count, case .ident(let p) = c[i], sel.pseudo == nil,
                        ["before", "after", "marker", "first-line", "first-letter", "footnote-call", "footnote-marker"].contains(p.asciiLower) else { return nil }
                    sel.pseudo = p.asciiLower; sel.spec.2 += 1
                    if cur.isEmpty { cur.append(.universal) }
                    break
                }
                if case .ident(let p) = c[i], ["before", "after", "first-line", "first-letter"].contains(p.asciiLower) {
                    sel.pseudo = p.asciiLower; sel.spec.2 += 1
                    if cur.isEmpty { cur.append(.universal) }
                    break
                }
                guard let s = sel.pseudoClass(c[i], nesting, depth) else { return nil }
                cur.append(s)
            default: return nil
            }
            started = true
            i += 1
        }
        flush()
        if !started || sel.parts.isEmpty || (relative && sel.parts.count < 2) { return nil }
        if let nesting, !sawAmp, !relative {
            sel.parts[0].combinator = .descendant
            sel.parts.insert(Compound(simples: [.isList(nesting, zero: false)], combinator: .descendant), at: 0)
            sel.addMax(nesting)
        } else if nesting != nil, !relative, c.first.flatMap(combinator) != nil { sel.addMax(nesting!) }
        return sel
    }
    private mutating func addMax(_ l: [Selector]) {
        if let m = l.map(\.spec).max(by: { $0 < $1 }) { spec = (spec.0 + m.0, spec.1 + m.1, spec.2 + m.2) }
    }
    private static func attr(_ b: [CV]) -> Simple? {
        var w = words(b)
        guard let f = w.first, case .ident(let n) = f else { return nil }
        w.removeFirst()
        if w.isEmpty { return .attr(n.asciiLower, op: "", value: "", ci: false) }
        var op = ""
        while let d = w.first, case .delim(let c) = d { op.unicodeScalars.append(Unicode.Scalar(c)!); w.removeFirst() }
        guard ["=", "~=", "|=", "^=", "$=", "*="].contains(op), let v = w.first else { return nil }
        let val: String
        switch v { case .ident(let s), .string(let s): val = s; default: return nil }
        let ci = w.count > 1 && w[1].isIdent("i")
        if w.count > 2 || (w.count == 2 && !ci && !w[1].isIdent("s")) { return nil }
        return .attr(n.asciiLower, op: op, value: val, ci: ci)
    }
    private mutating func pseudoClass(_ v: CV, _ nesting: [Selector]?, _ depth: Int) -> Simple? {
        switch v {
        case .ident(let raw):
            spec.1 += 1
            switch raw.asciiLower {
            case "root": return .root
            case "empty": return .empty
            case "scope": return .scope
            case "link", "any-link": return .link
            case "first-child": return .nth(a: 0, b: 1, last: false, of: nil, type: false)
            case "last-child": return .nth(a: 0, b: 1, last: true, of: nil, type: false)
            case "only-child": return .onlyChild
            case "first-of-type": return .nth(a: 0, b: 1, last: false, of: nil, type: true)
            case "last-of-type": return .nth(a: 0, b: 1, last: true, of: nil, type: true)
            case "only-of-type": return .onlyType
            case "hover", "active", "focus", "focus-within", "focus-visible", "visited", "target", "checked", "disabled": return .never
            default: return nil
            }
        case .function(let n, let args):
            switch n {
            case "is", "where", "matches":
                guard let l = Self.parseList(trimWS(args), nesting: nil, forgiving: true, depth: depth + 1) else { return nil }
                if n != "where" { addMax(l) }
                return .isList(l, zero: n == "where")
            case "not":
                guard let l = Self.parseList(trimWS(args), depth: depth + 1) else { return nil }
                addMax(l)
                return .not(l)
            case "has":
                guard let l = Self.parseList(trimWS(args), relative: true, depth: depth + 1) else { return nil }
                addMax(l)
                return .has(l)
            case "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type":
                spec.1 += 1
                var a = trimWS(args), of: [Selector]?
                let type = n.hasSuffix("type")
                if !type, let k = a.firstIndex(where: { $0.isIdent("of") }) {
                    guard let l = Self.parseList(trimWS(a[(k + 1)...]), depth: depth + 1) else { return nil }
                    of = l; addMax(l); a = trimWS(a[..<k])
                }
                guard let (x, y) = Self.anb(a) else { return nil }
                return .nth(a: x, b: y, last: n.contains("last"), of: of, type: type)
            default: return nil
            }
        default: return nil
        }
    }
    /// The An+B microsyntax, read from the serialised tokens.
    static func anb(_ a: [CV]) -> (Int, Int)? {
        var s = ""
        for v in a {
            switch v {
            case .ws: s += " "
            case .ident(let i): s += i.asciiLower
            case .number(let n, let int, let sg): guard int, abs(n) < 1e6 else { return nil }; s += (sg && n >= 0 ? "+" : "") + String(Int(n))
            case .dim(let n, let u, let int): guard int, abs(n) < 1e6 else { return nil }; s += String(Int(n)) + u
            case .delim(let d): s.unicodeScalars.append(Unicode.Scalar(d)!)
            default: return nil
            }
        }
        s = s.trimmed
        if s == "odd" { return (2, 1) }
        if s == "even" { return (2, 0) }
        if let n = Int(s) { return (0, n) }
        guard let k = s.firstIndex(of: "n") else { return nil }
        let pre = String(s[..<k]), post = s[s.index(after: k)...].filter { $0 != " " }
        let x: Int
        switch pre { case "", "+": x = 1; case "-": x = -1; default: guard let v = Int(pre) else { return nil }; x = v }
        if post.isEmpty { return (x, 0) }
        guard let f = post.first, f == "+" || f == "-", let y = Int(post) else { return nil }
        return (x, y)
    }

    // MARK: Matching

    func matches(_ n: Node, scope: Node? = nil) -> Bool { Self.match(parts, parts.count - 1, n, scope) }

    private static func match(_ p: [Compound], _ i: Int, _ n: Node, _ scope: Node?) -> Bool {
        for s in p[i].simples where !simple(s, n, scope) { return false }
        if i == 0 { return true }
        switch p[i].combinator {
        case .child: guard let q = n.parent, q.isElement else { return false }; return match(p, i - 1, q, scope)
        case .descendant:
            var q = n.parent
            while let x = q, x.isElement { if match(p, i - 1, x, scope) { return true }; q = x.parent }
            return false
        case .next: guard let q = n.previousElement else { return false }; return match(p, i - 1, q, scope)
        case .later:
            guard let par = n.parent, let k = par.indexOf(n) else { return false }
            for j in 0..<k where par.children[j].isElement { if match(p, i - 1, par.children[j], scope) { return true } }
            return false
        }
    }
    static func simple(_ s: Simple, _ n: Node, _ scope: Node?) -> Bool {
        switch s {
        case .universal: return true
        case .type(let t): return n.name == t || (n.ns != .html && n.name.asciiLower == t)
        case .id(let i): return n.id == i
        case .cls(let c): return n.hasClass(c)
        case .root: return n.parent?.kind == .document
        case .scope: if let scope { return n === scope }; return n.parent?.kind == .document
        case .never: return false
        case .link: return n.name == "a" && n.attr("href") != nil
        case .empty: return !n.children.contains { $0.isElement || ($0.kind == .text && !$0.name.isEmpty) }
        case .onlyChild: return (n.parent?.children.filter(\.isElement).count ?? 1) == 1
        case .onlyType: return (n.parent?.children.filter { $0.isElement && $0.name == n.name }.count ?? 1) == 1
        case .isList(let l, _): return l.contains { $0.pseudo == nil && $0.matches(n, scope: scope) }
        case .not(let l): return !l.contains { $0.matches(n, scope: scope) }
        case .has(let l): return l.contains { hasMatch($0, n) }
        case .nth(let a, let b, let last, let of, let type):
            if let of, !of.contains(where: { $0.matches(n, scope: scope) }) { return false }
            guard let p = n.parent else { return false }
            var idx = 0
            let seq: any Sequence<Node> = last ? AnySequence(p.children.reversed()) : AnySequence(p.children)
            for c in seq {
                guard let c = c as Node?, c.isElement else { continue }
                if type && c.name != n.name { continue }
                if let of, !of.contains(where: { $0.matches(c, scope: scope) }) { continue }
                idx += 1
                if c === n { break }
            }
            if a == 0 { return idx == b }
            return (idx - b) % a == 0 && (idx - b) / a >= 0
        case .attr(let name, let op, let value, let ci):
            guard var v = n.attr(name) else { return false }
            var value = value
            if ci { v = v.asciiLower; value = value.asciiLower }
            switch op {
            case "": return true
            case "=": return v == value
            case "~=": return !value.isEmpty && v.split(whereSeparator: \.isWhitespace).contains { $0 == value }
            case "|=": return v == value || v.hasPrefix(value + "-")
            case "^=": return !value.isEmpty && v.hasPrefix(value)
            case "$=": return !value.isEmpty && v.hasSuffix(value)
            default:
                if value.isEmpty { return false }
                let vu = Array(v.utf8), pu = Array(value.utf8)
                if pu.count > vu.count { return false }
                for i in 0...(vu.count - pu.count) where vu[i..<(i + pu.count)].elementsEqual(pu) { return true }
                return false
            }
        }
    }
    private static func hasMatch(_ s: Selector, _ n: Node) -> Bool {
        guard s.parts.count > 1 else { return false }
        func search(_ r: Node) -> Bool {
            if r.isElement && s.matches(r, scope: n) { return true }
            return r.children.contains { search($0) }
        }
        switch s.parts[1].combinator {
        case .descendant, .child: return n.children.contains { search($0) }
        default:
            guard let p = n.parent, let k = p.indexOf(n) else { return false }
            return p.children[(k + 1)...].contains { search($0) }
        }
    }
}
