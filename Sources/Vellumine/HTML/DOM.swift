/// A node of the document tree.
public final class Node {
    public enum Kind: Sendable { case document, element, text, comment, doctype, fragment }
    public enum Namespace: Sendable { case html, svg, mathml }

    public let kind: Kind
    /// The tag name for elements, the text for text and comments, the name for doctypes.
    public var name: String
    public var ns: Namespace = .html
    public var attributes: [(name: String, value: String)] = []
    public private(set) var children: [Node] = []
    public private(set) weak var parent: Node?
    /// The content fragment of a `template` element.
    public var templateContent: Node?
    public var publicID = "", systemID = ""
    public var quirks = false

    /// Layout bits: `styleDirty` means style must be recomputed for the subtree.
    public var styleDirty = true
    public var childDirty = true
    var style: ComputedStyle?

    public init(_ kind: Kind, _ name: String = "", ns: Namespace = .html) {
        self.kind = kind; self.name = name; self.ns = ns
    }

    public var isElement: Bool { kind == .element }
    /// The text of a text node.
    public var data: String { get { name } set { name = newValue; markStyleDirty() } }

    public func attr(_ n: String) -> String? {
        for a in attributes where a.name == n { return a.value }
        return nil
    }
    public func setAttr(_ n: String, _ v: String) {
        if let i = attributes.firstIndex(where: { $0.name == n }) { attributes[i].value = v } else { attributes.append((n, v)) }
        markStyleDirty()
    }
    public func markStyleDirty() {
        styleDirty = true
        var p = parent
        while let n = p, !n.childDirty { n.childDirty = true; p = n.parent }
    }
    public var id: String? { attr("id") }
    public func hasClass(_ c: String) -> Bool {
        guard let v = attr("class") else { return false }
        return v.utf8.split(whereSeparator: { $0 == 32 || ($0 >= 9 && $0 <= 13) }).contains { $0.elementsEqual(c.utf8) }
    }
    public func append(_ n: Node) { n.detach(); n.parent = self; children.append(n); markStyleDirty() }
    public func insert(_ n: Node, at i: Int) { n.detach(); n.parent = self; children.insert(n, at: min(i, children.count)); markStyleDirty() }
    public func insert(_ n: Node, before ref: Node?) {
        if let ref, let i = indexOf(ref) { n.detach(); insert(n, at: indexOf(ref) ?? i) } else { append(n) }
    }
    public func indexOf(_ n: Node) -> Int? { children.lastIndex { $0 === n } }
    public func detach() {
        guard let p = parent, let i = p.indexOf(self) else { return }
        p.children.remove(at: i); parent = nil; p.markStyleDirty()
    }
    public var previousElement: Node? {
        guard let p = parent, var i = p.indexOf(self) else { return nil }
        while i > 0 { i -= 1; if p.children[i].isElement { return p.children[i] } }
        return nil
    }
    public var textContent: String {
        switch kind {
        case .text: return name
        case .comment, .doctype: return ""
        default: return children.map(\.textContent).joined()
        }
    }
    public func walk(_ f: (Node) -> Void) { f(self); for c in children { c.walk(f) } }
    public func first(where f: (Node) -> Bool) -> Node? {
        if f(self) { return self }
        for c in children { if let r = c.first(where: f) { return r } }
        return nil
    }
    public func element(id: String) -> Node? { first { $0.isElement && $0.id == id } }

    /// The tree in the html5lib test format.
    public func dump(_ depth: Int = 0) -> String {
        let pad = "| " + String(repeating: "  ", count: depth)
        var s = ""
        switch kind {
        case .document, .fragment: return children.map { $0.dump(0) }.joined()
        case .doctype:
            s = pad + "<!DOCTYPE " + name
            if !publicID.isEmpty || !systemID.isEmpty { s += " \"\(publicID)\" \"\(systemID)\"" }
            return s + ">\n"
        case .text: return pad + "\"" + name + "\"\n"
        case .comment: return pad + "<!-- " + name + " -->\n"
        case .element:
            s = pad + "<" + (ns == .svg ? "svg " : ns == .mathml ? "math " : "") + name + ">\n"
            for a in attributes.sorted(by: { $0.name.unicodeScalars.lexicographicallyPrecedes($1.name.unicodeScalars) }) {
                s += "| " + String(repeating: "  ", count: depth + 1) + a.name + "=\"" + a.value + "\"\n"
            }
            if let t = templateContent {
                s += "| " + String(repeating: "  ", count: depth + 1) + "content\n"
                s += t.children.map { $0.dump(depth + 2) }.joined()
            }
            return s + children.map { $0.dump(depth + 1) }.joined()
        }
    }
}
