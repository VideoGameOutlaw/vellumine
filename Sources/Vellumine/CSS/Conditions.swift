public struct Viewport: Sendable, Equatable {
    public var width: Double, height: Double, print: Bool
    public init(width: Double, height: Double, print: Bool = false) { self.width = width; self.height = height; self.print = print }
}

/// Media and container queries. Unknown features are false.
struct QueryEval {
    let width: Double, height: Double?
    let print: Bool
    let vp: VP
    var container = false

    func mediaList(_ a: [CV]) -> Bool { a.isEmpty || splitCommas(a).contains { media($0) } }
    private func media(_ a: [CV]) -> Bool {
        var a = trimWS(a), neg = false
        if let f = a.first, case .ident(let i) = f, i.asciiLower == "not", a.count > 1, let t = a.dropFirst().first(where: { !$0.isWS }), case .ident = t { neg = true; a = trimWS(a.dropFirst()) }
        if let f = a.first, f.isIdent("only") { a = trimWS(a.dropFirst()) }
        if let f = a.first, case .ident(let t) = f, t.asciiLower != "not" {
            let type = t.asciiLower == "all" || (t.asciiLower == "print") == print && (t.asciiLower == "screen" || t.asciiLower == "print")
            var rest = trimWS(a.dropFirst())
            if rest.isEmpty { return type != neg }
            guard rest[0].isIdent("and") else { return false }
            rest = trimWS(rest.dropFirst())
            return (type && condition(rest) == true) != neg
        }
        return condition(a) ?? false
    }
    func condition(_ a: [CV], _ depth: Int = 0) -> Bool? {
        let w = words(a)
        if w.isEmpty || depth > 24 { return nil }
        if w[0].isIdent("not") { return w.count == 2 ? term(w[1], depth).map { !$0 } : nil }
        var r = term(w[0], depth), i = 1
        while i + 1 < w.count {
            let t = term(w[i + 1], depth)
            if w[i].isIdent("and") { r = r == false || t == false ? false : r == nil || t == nil ? nil : true } else if w[i].isIdent("or") { r = r == true || t == true ? true : r == nil || t == nil ? nil : false } else { return nil }
            i += 2
        }
        return r
    }
    private func term(_ v: CV, _ depth: Int) -> Bool? {
        guard case .block(40, let b) = v else { return nil }
        let w = words(b)
        if let f = w.first, case .block = f { return condition(b, depth + 1) }
        if let f = w.first, f.isIdent("not") { return condition(b, depth + 1) }
        return feature(b)
    }
    private func value(_ n: String) -> Double? {
        switch n {
        case "width", "inline-size", "device-width": return width
        case "height", "block-size", "device-height": return height
        case "aspect-ratio": return height.map { $0 > 0 ? width / $0 : 0 }
        default: return nil
        }
    }
    private func num(_ a: [CV]) -> Double? {
        if a.count == 3, a[1].isDelim("/"), let x = vp.number(a[0]), let y = vp.number(a[2]), y != 0 { return x / y }
        guard a.count == 1 else { return nil }
        return vp.px(a[0]) ?? vp.number(a[0])
    }
    private func feature(_ b: [CV]) -> Bool? {
        let w = words(b)
        if let c = w.firstIndex(of: .colon), c == 1, case .ident(let raw) = w[0] {
            let n = raw.asciiLower, v = Array(w[2...])
            if n.hasPrefix("min-"), let x = value(String(n.dropFirst(4))), let y = num(v) { return x >= y }
            if n.hasPrefix("max-"), let x = value(String(n.dropFirst(4))), let y = num(v) { return x <= y }
            if n == "orientation" { guard let height else { return nil }; return v.first?.isIdent(width > height ? "landscape" : "portrait") ?? false }
            if n == "prefers-color-scheme" { return v.first?.isIdent("light") ?? false }
            if n == "prefers-reduced-motion" { return v.first?.isIdent("no-preference") ?? false }
            if let x = value(n), let y = num(v) { return abs(x - y) < 0.01 }
            return nil
        }
        if w.count == 1, case .ident(let n) = w[0] { return value(n.asciiLower).map { $0 != 0 } }
        // Range syntax.
        var parts: [[CV]] = [[]], ops: [String] = [], i = 0
        while i < w.count {
            if w[i].isDelim("<") || w[i].isDelim(">") || w[i].isDelim("=") {
                var o = w[i].isDelim("<") ? "<" : w[i].isDelim(">") ? ">" : "="
                if o != "=", i + 1 < w.count, w[i + 1].isDelim("=") { o += "="; i += 1 }
                ops.append(o); parts.append([])
            } else { parts[parts.count - 1].append(w[i]) }
            i += 1
        }
        func val(_ a: [CV]) -> Double? { if a.count == 1, case .ident(let n) = a[0] { return value(n.asciiLower) }; return num(a) }
        guard !ops.isEmpty, ops.count <= 2 else { return nil }
        var ok = true
        for k in 0..<ops.count {
            guard let x = val(parts[k]), let y = val(parts[k + 1]) else { return nil }
            switch ops[k] { case "<": ok = ok && x < y; case "<=": ok = ok && x <= y; case ">": ok = ok && x > y; case ">=": ok = ok && x >= y; default: ok = ok && x == y }
        }
        return ok
    }
}

enum Supports {
    static func eval(_ a: [CV], _ depth: Int = 0) -> Bool {
        let w = words(a)
        if w.isEmpty || depth > 24 { return false }
        if w[0].isIdent("not") { return w.count == 2 && !term(w[1], depth) }
        var r = term(w[0], depth), i = 1
        while i + 1 < w.count { let t = term(w[i + 1], depth); r = w[i].isIdent("or") ? r || t : r && t; i += 2 }
        return r
    }
    private static func term(_ v: CV, _ depth: Int) -> Bool {
        if case .function("selector", let b) = v { return Selector.parseList(trimWS(b)) != nil }
        guard case .block(40, let b) = v else { return false }
        if let f = words(b).first, case .block = f { return eval(b, depth + 1) }
        if let f = words(b).first, f.isIdent("not") { return eval(b, depth + 1) }
        let (d, _) = StyleSheet.declarations(b)
        guard let x = d.first else { return false }
        return StyleResolver.valid(x)
    }
}
