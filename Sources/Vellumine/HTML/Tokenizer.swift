typealias Attr = (name: String, value: String)

enum HTMLToken {
    case doctype(name: String, pub: String?, sys: String?, forceQuirks: Bool)
    case start(String, [Attr], selfClosing: Bool)
    case end(String)
    case comment(String)
    case chars(String)
    case eof
}

enum Entities {
    static let map: [String: String] = {
        var m: [String: String] = [:]
        for e in EntityData.text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let kv = e.split(separator: "=", maxSplits: 1)
            var v = ""
            for h in kv[1].split(separator: "+") { v.unicodeScalars.append(Unicode.Scalar(UInt32(h, radix: 16)!)!) }
            m[String(kv[0])] = v
        }
        return m
    }()
    static let maxLength = 33
    static let windows1252: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]
}

/// The WHATWG tokenizer, working on Unicode scalars.
struct HTMLTokenizer {
    enum Mode { case data, rcdata, rawtext, script, plaintext }
    let s: [UInt32]
    var i = 0
    var mode = Mode.data
    var lastStart = ""
    var allowCDATA = false
    private var queue: [HTMLToken] = []
    private var text: [UInt32] = []

    init(_ src: String) {
        var out: [UInt32] = []
        out.reserveCapacity(src.utf8.count)
        var prevCR = false
        for u in src.unicodeScalars {
            let c = u.value
            if c == 10 && prevCR { prevCR = false; continue }
            prevCR = c == 13
            out.append(c == 13 ? 10 : c)
        }
        s = out
    }

    @inline(__always) func at(_ k: Int) -> UInt32? { k < s.count ? s[k] : nil }
    static func ws(_ c: UInt32) -> Bool { c == 9 || c == 10 || c == 12 || c == 32 }
    static func alpha(_ c: UInt32) -> Bool { (c | 32) >= 97 && (c | 32) <= 122 && c < 128 }
    static func lower(_ c: UInt32) -> UInt32 { c >= 65 && c <= 90 ? c + 32 : c }
    static func str(_ a: some Sequence<UInt32>) -> String {
        var v = String.UnicodeScalarView()
        for c in a { v.append(Unicode.Scalar(c) ?? "\u{FFFD}") }
        return String(v)
    }
    func startsWith(_ t: String, at k: Int, ci: Bool = false) -> Bool {
        var j = k
        for u in t.unicodeScalars {
            guard let c = at(j) else { return false }
            if (ci ? Self.lower(c) : c) != (ci ? Self.lower(u.value) : u.value) { return false }
            j += 1
        }
        return true
    }

    mutating func next() -> HTMLToken {
        while queue.isEmpty { step() }
        return queue.removeFirst()
    }
    private mutating func flush() {
        if !text.isEmpty { queue.append(.chars(Self.str(text))); text.removeAll(keepingCapacity: true) }
    }
    private mutating func emit(_ t: HTMLToken) { flush(); queue.append(t) }

    /// Consumes text up to the next non-text token.
    private mutating func step() {
        switch mode {
        case .plaintext:
            while let c = at(i) { text.append(c == 0 ? 0xFFFD : c); i += 1 }
            emit(.eof)
        case .data:
            while let c = at(i) {
                if c == 38 { i += 1; let r = charRef(inAttr: false); text += r; continue }
                if c == 60 {
                    if tagOpen() { return }
                    continue
                }
                text.append(c); i += 1
            }
            emit(.eof)
        case .rcdata, .rawtext, .script:
            while let c = at(i) {
                if c == 38 && mode == .rcdata { i += 1; let r = charRef(inAttr: false); text += r; continue }
                if c == 60 {
                    if mode == .script, startsWith("<!--", at: i) {
                        if scriptEscaped() { return }
                        continue
                    }
                    if appropriateEnd(i) { endTag(i + 2); mode = .data; return }
                }
                text.append(c == 0 ? 0xFFFD : c); i += 1
            }
            emit(.eof)
        }
    }
    private func appropriateEnd(_ k: Int) -> Bool {
        guard at(k) == 60, at(k + 1) == 47, startsWith(lastStart, at: k + 2, ci: true), !lastStart.isEmpty else { return false }
        guard let c = at(k + 2 + lastStart.unicodeScalars.count) else { return false }
        return Self.ws(c) || c == 47 || c == 62
    }
    /// Script data escaped and double escaped states. Returns true when a token was emitted.
    private mutating func scriptEscaped() -> Bool {
        text.append(contentsOf: [60, 33, 45, 45]); i += 4
        var dashes = 2, double = false
        while let c = at(i) {
            if c == 45 { dashes += 1; text.append(c); i += 1; continue }
            if c == 62 && dashes >= 2 { text.append(c); i += 1; return false }
            dashes = 0
            if c == 60 {
                if !double {
                    if appropriateEnd(i) { endTag(i + 2); mode = .data; return true }
                    if startsWith("<script", at: i, ci: true), let e = at(i + 7), Self.ws(e) || e == 47 || e == 62 {
                        for k in 0..<8 { text.append(s[i + k]) }
                        i += 8; double = true; continue
                    }
                } else if startsWith("</script", at: i, ci: true), let e = at(i + 8), Self.ws(e) || e == 47 || e == 62 {
                    for k in 0..<9 { text.append(s[i + k]) }
                    i += 9; double = false; continue
                }
            }
            text.append(c == 0 ? 0xFFFD : c); i += 1
        }
        return false
    }

    private mutating func tagOpen() -> Bool {
        guard let c = at(i + 1) else { text.append(60); i += 1; return false }
        if Self.alpha(c) { startTag(i + 1); return true }
        if c == 47 {
            guard let d = at(i + 2) else { text.append(contentsOf: [60, 47]); i += 2; return false }
            if Self.alpha(d) { endTag(i + 2); return true }
            if d == 62 { i += 3; return false }
            i += 2; bogusComment(); return true
        }
        if c == 33 { i += 2; markup(); return true }
        if c == 63 { i += 1; bogusComment(); return true }
        text.append(60); i += 1
        return false
    }
    private mutating func bogusComment() {
        var t: [UInt32] = []
        while let c = at(i), c != 62 { t.append(c == 0 ? 0xFFFD : c); i += 1 }
        i += 1
        emit(.comment(Self.str(t)))
    }
    private mutating func markup() {
        if startsWith("--", at: i) { i += 2; comment(); return }
        if startsWith("doctype", at: i, ci: true) { i += 7; doctype(); return }
        if startsWith("[CDATA[", at: i), allowCDATA {
            i += 7
            while let c = at(i) {
                if startsWith("]]>", at: i) { i += 3; flush(); if queue.isEmpty { queue.append(.chars("")) }; return }
                text.append(c); i += 1
            }
            emit(.eof)
            return
        }
        bogusComment()
    }
    private mutating func comment() {
        var t: [UInt32] = []
        if at(i) == 62 { i += 1; emit(.comment("")); return }
        if startsWith("->", at: i) { i += 2; emit(.comment("")); return }
        while let c = at(i) {
            if c == 45 && at(i + 1) == 45 {
                if at(i + 2) == 62 { i += 3; emit(.comment(Self.str(t))); return }
                if at(i + 2) == 33 {
                    if at(i + 3) == 62 { i += 4; emit(.comment(Self.str(t))); return }
                    if at(i + 3) == nil { i += 3; break }
                }
                if at(i + 2) == nil { i += 2; break }
            } else if c == 45 && at(i + 1) == nil { i += 1; break }
            t.append(c == 0 ? 0xFFFD : c); i += 1
        }
        emit(.comment(Self.str(t)))
    }
    private mutating func skipWS() { while let c = at(i), Self.ws(c) { i += 1 } }
    private mutating func doctype() {
        skipWS()
        var name: [UInt32] = [], pub: String?, sys: String?, quirks = false
        func done() -> HTMLToken { .doctype(name: Self.str(name), pub: pub, sys: sys, forceQuirks: quirks) }
        if at(i) == nil || at(i) == 62 { quirks = true; i += 1; emit(done()); return }
        while let c = at(i), !Self.ws(c), c != 62 { name.append(c == 0 ? 0xFFFD : Self.lower(c)); i += 1 }
        skipWS()
        if at(i) == nil { quirks = true; emit(done()); return }
        if at(i) == 62 { i += 1; emit(done()); return }
        func bogus(_ me: inout Self) {
            while let c = me.at(me.i), c != 62 { me.i += 1 }
            me.i += 1; me.emit(done())
        }
        func quoted(_ me: inout Self) -> String? {
            guard let q = me.at(me.i), q == 34 || q == 39 else { return nil }
            me.i += 1
            var t: [UInt32] = []
            while let c = me.at(me.i), c != q {
                if c == 62 { quirks = true; return Self.str(t) }
                t.append(c == 0 ? 0xFFFD : c); me.i += 1
            }
            if me.at(me.i) == nil { quirks = true } else { me.i += 1 }
            return Self.str(t)
        }
        if startsWith("public", at: i, ci: true) {
            i += 6; skipWS()
            pub = quoted(&self)
            if pub == nil { quirks = true; bogus(&self); return }
            if !quirks {
                skipWS()
                if at(i) == 34 || at(i) == 39 { sys = quoted(&self) }
            }
        } else if startsWith("system", at: i, ci: true) {
            i += 6; skipWS()
            sys = quoted(&self)
            if sys == nil { quirks = true; bogus(&self); return }
        } else { quirks = true; bogus(&self); return }
        skipWS()
        if at(i) == nil { quirks = true }
        if at(i) == 62 || at(i) == nil { i += 1; emit(done()); return }
        if sys == nil { quirks = true }
        bogus(&self)
    }

    private mutating func tagName(_ k: Int) -> String? {
        i = k
        var n: [UInt32] = []
        while let c = at(i) {
            if Self.ws(c) || c == 47 || c == 62 { return Self.str(n) }
            n.append(c == 0 ? 0xFFFD : Self.lower(c)); i += 1
        }
        return nil
    }
    private mutating func startTag(_ k: Int) {
        guard let n = tagName(k), let (a, sc) = attrs() else { i = s.count; emit(.eof); return }
        lastStart = n
        emit(.start(n, a, selfClosing: sc))
    }
    private mutating func endTag(_ k: Int) {
        guard let n = tagName(k), attrs() != nil else { i = s.count; emit(.eof); return }
        emit(.end(n))
    }
    /// Attributes up to and including the closing bracket; nil at end of file.
    private mutating func attrs() -> ([Attr], Bool)? {
        var out: [Attr] = []
        while true {
            skipWS()
            guard let c = at(i) else { return nil }
            if c == 62 { i += 1; return (out, false) }
            if c == 47 {
                i += 1
                if at(i) == 62 { i += 1; return (out, true) }
                continue
            }
            var n: [UInt32] = []
            if c == 61 { n.append(c); i += 1 }
            while let d = at(i), !Self.ws(d), d != 47, d != 62, d != 61 { n.append(d == 0 ? 0xFFFD : Self.lower(d)); i += 1 }
            skipWS()
            var v: [UInt32] = []
            if at(i) == 61 {
                i += 1; skipWS()
                guard let q = at(i) else { return nil }
                if q == 34 || q == 39 {
                    i += 1
                    while true {
                        guard let d = at(i) else { return nil }
                        i += 1
                        if d == q { break }
                        if d == 38 { v += charRef(inAttr: true) } else { v.append(d == 0 ? 0xFFFD : d) }
                    }
                } else if q != 62 {
                    while true {
                        guard let d = at(i) else { return nil }
                        if Self.ws(d) || d == 62 { break }
                        i += 1
                        if d == 38 { v += charRef(inAttr: true) } else { v.append(d == 0 ? 0xFFFD : d) }
                    }
                }
            }
            let name = Self.str(n)
            if !out.contains(where: { $0.name == name }) { out.append((name, Self.str(v))) }
        }
    }

    /// Called after the ampersand.
    private mutating func charRef(inAttr: Bool) -> [UInt32] {
        guard let c = at(i) else { return [38] }
        if c == 35 {
            var k = i + 1, hex = false
            if let x = at(k), x | 32 == 120 { hex = true; k += 1 }
            let st = k
            var v: UInt64 = 0
            while let d = at(k) {
                let dv: UInt32
                if d >= 48 && d <= 57 { dv = d - 48 } else if hex, d | 32 >= 97, d | 32 <= 102 { dv = (d | 32) - 87 } else { break }
                v = min(v * (hex ? 16 : 10) + UInt64(dv), 0x110000); k += 1
            }
            if k == st { return [38] }
            if at(k) == 59 { k += 1 }
            i = k
            var u = UInt32(v)
            if u == 0 || u > 0x10FFFF || (u >= 0xD800 && u <= 0xDFFF) { u = 0xFFFD }
            if u >= 0x80 && u <= 0x9F { u = Entities.windows1252[Int(u - 0x80)] }
            return [u]
        }
        var k = i, best: (Int, String)?, name = ""
        while k < s.count, k - i < Entities.maxLength, s[k] < 128, Self.alpha(s[k]) || (s[k] >= 48 && s[k] <= 57) || s[k] == 59 {
            name.unicodeScalars.append(Unicode.Scalar(s[k])!)
            k += 1
            if let v = Entities.map[name] { best = (k, v) }
            if s[k - 1] == 59 { break }
        }
        guard let (end, v) = best else { return [38] }
        if inAttr, s[end - 1] != 59, let n = at(end), n == 61 || Self.alpha(n) || (n >= 48 && n <= 57) { return [38] }
        i = end
        return v.unicodeScalars.map(\.value)
    }
}
