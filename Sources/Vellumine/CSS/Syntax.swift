/// A component value of CSS Syntax Level 3. Functions and blocks carry their content.
indirect enum CV: Equatable, Sendable {
    case ident(String), function(String, [CV]), at(String), hash(String, id: Bool), string(String), url(String)
    case number(Double, int: Bool, signed: Bool), percent(Double), dim(Double, String, int: Bool)
    case delim(UInt32), ws, colon, semicolon, comma, block(UInt8, [CV]), bad, cdo, cdc
    case close(UInt8)

    var isWS: Bool { if case .ws = self { return true }; return false }
    func isDelim(_ c: Character) -> Bool { if case .delim(let d) = self { return d == c.unicodeScalars.first!.value }; return false }
    func isIdent(_ s: String) -> Bool { if case .ident(let i) = self { return i.equalsCI(s) }; return false }
}

extension String {
    func equalsCI(_ o: String) -> Bool { utf8.count == o.utf8.count && (self == o || asciiLower == o.asciiLower) }
    var asciiLower: String {
        if !utf8.contains(where: { $0 >= 65 && $0 <= 90 }) { return self }
        return String(decoding: utf8.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }, as: UTF8.self)
    }
    var trimmed: String {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace { s.removeFirst() }
        while let f = s.last, f.isWhitespace { s.removeLast() }
        return String(s)
    }
}

struct CSSTokenizer {
    let s: [UInt32]
    var i = 0
    static let maxDepth = 96

    init(_ src: String) {
        var out: [UInt32] = []
        out.reserveCapacity(src.utf8.count)
        var cr = false
        for u in src.unicodeScalars {
            let c = u.value
            if c == 10 && cr { cr = false; continue }
            cr = c == 13
            out.append(c == 13 || c == 12 ? 10 : c == 0 ? 0xFFFD : c)
        }
        s = out
    }
    @inline(__always) private func at(_ k: Int) -> UInt32 { k < s.count ? s[k] : 0xFFFF_FFFF }
    private static func ws(_ c: UInt32) -> Bool { c == 32 || c == 9 || c == 10 }
    private static func digit(_ c: UInt32) -> Bool { c >= 48 && c <= 57 }
    private static func hex(_ c: UInt32) -> Bool { digit(c) || (c | 32 >= 97 && c | 32 <= 102 && c < 128) }
    private static func nameStart(_ c: UInt32) -> Bool { c == 95 || (c >= 128 && c != 0xFFFF_FFFF) || (c < 128 && c | 32 >= 97 && c | 32 <= 122) }
    private static func nameChar(_ c: UInt32) -> Bool { nameStart(c) || digit(c) || c == 45 }
    private func validEscape(_ k: Int) -> Bool { at(k) == 92 && at(k + 1) != 10 && k + 1 < s.count }
    private func startsIdent(_ k: Int) -> Bool {
        let c = at(k)
        if c == 45 { return Self.nameStart(at(k + 1)) || at(k + 1) == 45 || validEscape(k + 1) }
        return Self.nameStart(c) || validEscape(k)
    }
    private func startsNumber(_ k: Int) -> Bool {
        var k = k
        if at(k) == 43 || at(k) == 45 { k += 1 }
        return Self.digit(at(k)) || (at(k) == 46 && Self.digit(at(k + 1)))
    }
    private mutating func escape() -> UInt32 {
        i += 1
        if i >= s.count { return 0xFFFD }
        if Self.hex(s[i]) {
            var v: UInt32 = 0, n = 0
            while n < 6, i < s.count, Self.hex(s[i]) { v = v * 16 + (Self.digit(s[i]) ? s[i] - 48 : (s[i] | 32) - 87); i += 1; n += 1 }
            if i < s.count, Self.ws(s[i]) { i += 1 }
            return v == 0 || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF) ? 0xFFFD : v
        }
        i += 1
        return s[i - 1]
    }
    private mutating func name() -> String {
        var o: [UInt32] = []
        while true {
            if Self.nameChar(at(i)) { o.append(s[i]); i += 1 } else if validEscape(i) { o.append(escape()) } else { break }
        }
        return HTMLTokenizer.str(o)
    }
    private mutating func number() -> (Double, Bool) {
        var t = "", int = true
        func c(_ u: UInt32) -> Character { Character(Unicode.Scalar(u)!) }
        if at(i) == 43 || at(i) == 45 { t.append(c(s[i])); i += 1 }
        while Self.digit(at(i)) { t.append(c(s[i])); i += 1 }
        if at(i) == 46, Self.digit(at(i + 1)) {
            int = false
            if t.isEmpty || t == "-" || t == "+" { t += "0" }
            t.append("."); i += 1
            while Self.digit(at(i)) { t.append(c(s[i])); i += 1 }
        }
        if at(i) | 32 == 101 {
            let sg = at(i + 1) == 43 || at(i + 1) == 45
            if Self.digit(at(i + (sg ? 2 : 1))) {
                int = false
                t.append("e"); i += 1
                if sg { t.append(c(s[i])); i += 1 }
                while Self.digit(at(i)) { t.append(c(s[i])); i += 1 }
            }
        }
        let v = Double(t) ?? 0
        return (v.isFinite ? v : (v < 0 ? -3.4e38 : 3.4e38), int)
    }
    private mutating func string(_ q: UInt32) -> CV {
        i += 1
        var o: [UInt32] = []
        while i < s.count {
            let c = s[i]
            if c == q { i += 1; return .string(HTMLTokenizer.str(o)) }
            if c == 10 { return .bad }
            if c == 92 {
                if i + 1 >= s.count { i += 1; continue }
                if s[i + 1] == 10 { i += 2; continue }
                o.append(escape()); continue
            }
            o.append(c); i += 1
        }
        return .string(HTMLTokenizer.str(o))
    }
    private mutating func url() -> CV {
        while Self.ws(at(i)) { i += 1 }
        var o: [UInt32] = []
        while i < s.count {
            let c = s[i]
            if c == 41 { i += 1; return .url(HTMLTokenizer.str(o)) }
            if Self.ws(c) {
                while Self.ws(at(i)) { i += 1 }
                if i >= s.count { break }
                if s[i] == 41 { i += 1; return .url(HTMLTokenizer.str(o)) }
                return badURL()
            }
            if c == 34 || c == 39 || c == 40 || c < 32 { return badURL() }
            if c == 92 { if validEscape(i) { o.append(escape()); continue }; return badURL() }
            o.append(c); i += 1
        }
        return .url(HTMLTokenizer.str(o))
    }
    private mutating func badURL() -> CV {
        while i < s.count {
            if s[i] == 41 { i += 1; break }
            if validEscape(i) { _ = escape() } else { i += 1 }
        }
        return .bad
    }

    /// One flat token. Open brackets come back as empty blocks, closers as `.close`.
    mutating func token() -> CV? {
        while at(i) == 47 && at(i + 1) == 42 {
            i += 2
            while i < s.count, !(at(i) == 42 && at(i + 1) == 47) { i += 1 }
            i = min(i + 2, s.count)
        }
        guard i < s.count else { return nil }
        let c = s[i]
        if Self.ws(c) { while Self.ws(at(i)) { i += 1 }; return .ws }
        switch c {
        case 34, 39: return string(c)
        case 35:
            if Self.nameChar(at(i + 1)) || validEscape(i + 1) {
                i += 1
                let id = startsIdent(i)
                return .hash(name(), id: id)
            }
        case 44: i += 1; return .comma
        case 58: i += 1; return .colon
        case 59: i += 1; return .semicolon
        case 40, 91, 123: i += 1; return .block(UInt8(c), [])
        case 41, 93, 125: i += 1; return .close(UInt8(c))
        case 60: if at(i + 1) == 33 && at(i + 2) == 45 && at(i + 3) == 45 { i += 4; return .cdo }
        case 64: if startsIdent(i + 1) { i += 1; return .at(name()) }
        case 45 where at(i + 1) == 45 && at(i + 2) == 62: i += 3; return .cdc
        default: break
        }
        if startsNumber(i) {
            let signed = c == 43 || c == 45
            let (v, int) = number()
            if startsIdent(i) { return .dim(v, name().asciiLower, int: int) }
            if at(i) == 37 { i += 1; return .percent(v) }
            return .number(v, int: int, signed: signed)
        }
        if startsIdent(i) {
            let n = name()
            if at(i) == 40 {
                i += 1
                if n.equalsCI("url") {
                    var k = i
                    while Self.ws(at(k)) { k += 1 }
                    if at(k) != 34 && at(k) != 39 { return url() }
                }
                return .function(n.asciiLower, [])
            }
            return .ident(n)
        }
        i += 1
        return .delim(c)
    }

    /// The whole input as nested component values.
    static func parse(_ src: String) -> [CV] {
        var t = CSSTokenizer(src)
        var stack: [(CV, [CV], UInt8)] = []
        var cur: [CV] = []
        func pop() {
            let (open, outer, _) = stack.removeLast()
            let inner = cur
            cur = outer
            switch open {
            case .function(let n, _):
                if n == "url", let f = inner.first(where: { !$0.isWS }), case .string(let u) = f { cur.append(.url(u)) } else { cur.append(.function(n, inner)) }
            case .block(let b, _): cur.append(.block(b, inner))
            default: break
            }
        }
        while let v = t.token() {
            switch v {
            case .function, .block:
                if stack.count >= maxDepth { cur.append(.bad); continue }
                var close: UInt8 = 41
                if case .block(let b, _) = v { close = b == 40 ? 41 : b + 2 }
                stack.append((v, cur, close)); cur = []
            case .close(let c):
                if let top = stack.last, top.2 == c { pop() } else { cur.append(v) }
            default: cur.append(v)
            }
        }
        while !stack.isEmpty { pop() }
        return cur
    }
}

func trimWS(_ a: ArraySlice<CV>) -> [CV] {
    var a = a
    while let f = a.first, f.isWS { a.removeFirst() }
    while let l = a.last, l.isWS { a.removeLast() }
    return Array(a)
}
func trimWS(_ a: [CV]) -> [CV] { trimWS(a[...]) }
func splitCommas(_ a: [CV]) -> [[CV]] { a.split(separator: .comma, omittingEmptySubsequences: false).map { trimWS($0) } }
func splitSlash(_ a: [CV]) -> [[CV]] { a.split(omittingEmptySubsequences: false, whereSeparator: { $0.isDelim("/") }).map { trimWS($0) } }
func words(_ a: [CV]) -> [CV] { a.filter { !$0.isWS } }

struct Declaration: Sendable {
    var name: String
    var value: [CV]
    var important: Bool
}

struct StyleRule: Sendable {
    var selectors: [Selector]
    var declarations: [Declaration]
    var layer: Int
    var conditions: [RuleCondition]
    var order: Int
}
enum RuleCondition: Sendable { case media([CV]), container(String?, [CV]) }

struct PageRule: Sendable { var selector: String; var declarations: [Declaration]; var margins: [(String, [Declaration])] }

/// A parsed style sheet. Nested style rules are flattened with `:is()`.
struct StyleSheet: Sendable {
    var rules: [StyleRule] = []
    var pages: [PageRule] = []
    var layers: [String] = []

    private var anonymous = 0
    private static let maxNesting = 24

    mutating func add(_ src: String) { walk(CSSTokenizer.parse(src), layer: "", conds: [], parent: nil, depth: 0) }

    private mutating func layerIndex(_ n: String) -> Int {
        if n.isEmpty { return Int.max }
        if let i = layers.firstIndex(of: n) { return i }
        let parts = n.split(separator: ".").map(String.init)
        if parts.count > 1 { _ = layerIndex(parts.dropLast().joined(separator: ".")) }
        if let i = layers.firstIndex(of: n) { return i }
        layers.append(n)
        return layers.count - 1
    }
    private mutating func walk(_ cvs: [CV], layer: String, conds: [RuleCondition], parent: [Selector]?, depth: Int) {
        var i = 0
        if depth > Self.maxNesting { return }
        while i < cvs.count {
            switch cvs[i] {
            case .ws, .cdo, .cdc, .semicolon: i += 1
            case .at(let name):
                var j = i + 1
                while j < cvs.count { if case .semicolon = cvs[j] { break }; if case .block(123, _) = cvs[j] { break }; j += 1 }
                let prelude = trimWS(cvs[(i + 1)..<j])
                var body: [CV]?
                if j < cvs.count, case .block(123, let b) = cvs[j] { body = b }
                atRule(name.asciiLower, prelude, body, layer: layer, conds: conds, parent: parent, depth: depth)
                i = j + 1
            default:
                var j = i
                while j < cvs.count { if case .block(123, _) = cvs[j] { break }; j += 1 }
                if j < cvs.count, case .block(123, let b) = cvs[j], let sel = Selector.parseList(trimWS(cvs[i..<j]), nesting: parent) {
                    styleBlock(sel, b, layer: layer, conds: conds, depth: depth)
                }
                i = j + 1
            }
        }
    }
    private mutating func styleBlock(_ sel: [Selector], _ b: [CV], layer: String, conds: [RuleCondition], depth: Int) {
        let (decls, nested) = Self.declarations(b)
        rules.append(StyleRule(selectors: sel, declarations: decls, layer: layerIndex(layer), conditions: conds, order: rules.count))
        if !nested.isEmpty { walk(nested, layer: layer, conds: conds, parent: sel, depth: depth + 1) }
    }
    private mutating func atRule(_ n: String, _ prelude: [CV], _ body: [CV]?, layer: String, conds: [RuleCondition], parent: [Selector]?, depth: Int) {
        func inner(_ me: inout Self, _ b: [CV], _ l: String, _ c: [RuleCondition]) {
            if let parent { me.styleBlock(parent, b, layer: l, conds: c, depth: depth + 1) } else { me.walk(b, layer: l, conds: c, parent: nil, depth: depth + 1) }
        }
        switch n {
        case "media": if let body { inner(&self, body, layer, conds + [.media(prelude)]) }
        case "supports": if let body, Supports.eval(prelude) { inner(&self, body, layer, conds) }
        case "container":
            guard let body else { return }
            var p = prelude, name: String?
            if let f = p.first, case .ident(let id) = f, !id.equalsCI("not") { name = id; p = trimWS(p.dropFirst()) }
            inner(&self, body, layer, conds + [.container(name, p)])
        case "layer":
            let names = splitCommas(prelude).map { p -> String in
                p.map { if case .ident(let s) = $0 { return s }; return $0.isDelim(".") ? "." : "" }.joined()
            }
            let pre = layer.isEmpty ? "" : layer + "."
            guard let body else { for x in names where !x.isEmpty { _ = layerIndex(pre + x) }; return }
            var x = names.first ?? ""
            if x.isEmpty { anonymous += 1; x = "#\(anonymous)" }
            _ = layerIndex(pre + x)
            inner(&self, body, pre + x, conds)
        case "page":
            guard let body else { return }
            let (d, _) = Self.declarations(body)
            var m: [(String, [Declaration])] = []
            var k = 0
            while k < body.count {
                if case .at(let box) = body[k], let j = body[k...].firstIndex(where: { if case .block(123, _) = $0 { return true }; return false }), case .block(_, let bb) = body[j] {
                    m.append((box.asciiLower, Self.declarations(bb).0)); k = j
                }
                k += 1
            }
            let sel = prelude.map { v -> String in if case .ident(let s) = v { return s.asciiLower }; if case .colon = v { return ":" }; return "" }.joined()
            pages.append(PageRule(selector: sel, declarations: d, margins: m))
        default: break
        }
    }

    /// Declarations of a block, and what remains: nested rules.
    static func declarations(_ b: [CV]) -> ([Declaration], [CV]) {
        var out: [Declaration] = [], nested: [CV] = []
        var i = 0
        while i < b.count {
            switch b[i] {
            case .ws, .semicolon: i += 1
            case .at:
                var j = i
                while j < b.count { if case .semicolon = b[j] { break }; if case .block(123, _) = b[j] { break }; j += 1 }
                nested += b[i..<min(j + 1, b.count)]
                i = j + 1
            default:
                var j = i
                while j < b.count { if case .semicolon = b[j] { break }; j += 1 }
                if let d = declaration(b[i..<j]) {
                    out.append(d); i = j + 1
                } else {
                    var k = i
                    while k < b.count { if case .block(123, _) = b[k] { break }; if case .semicolon = b[k] { break }; k += 1 }
                    if k < b.count, case .block = b[k] { nested += b[i...k] }
                    i = k + 1
                }
            }
        }
        return (out, nested)
    }
    private static func declaration(_ a: ArraySlice<CV>) -> Declaration? {
        guard let f = a.first, case .ident(let raw) = f else { return nil }
        var r = a.dropFirst()
        while let w = r.first, w.isWS { r.removeFirst() }
        guard let c = r.first, case .colon = c else { return nil }
        var v = trimWS(r.dropFirst()), imp = false
        if v.count >= 2, v.last!.isIdent("important") {
            var k = v.count - 2
            while k > 0, v[k].isWS { k -= 1 }
            if v[k].isDelim("!") { imp = true; v = trimWS(v[..<k]) }
        }
        let custom = raw.hasPrefix("--")
        if v.contains(where: { if case .bad = $0 { return true }; if case .close = $0 { return true }; return $0.isDelim("!") }) { return nil }
        if !custom, v.contains(where: { if case .block(123, _) = $0 { return true }; return false }) { return nil }
        if v.isEmpty && !custom { return Declaration(name: raw.asciiLower, value: [], important: imp) }
        return Declaration(name: custom ? raw : raw.asciiLower, value: v, important: imp)
    }
}
