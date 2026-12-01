import Testing
@testable import Vellumine

/// A small deterministic generator.
struct RNG {
    var s: UInt32
    init(_ seed: Int) { s = UInt32(truncatingIfNeeded: seed &* 2654435761 &+ 12345) | 1; for _ in 0..<8 { _ = next() } }
    mutating func next() -> UInt32 { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s }
    mutating func int(_ a: Int, _ b: Int) -> Int { a + Int(next() % UInt32(b - a + 1)) }
    mutating func pick<T>(_ a: [T]) -> T { a[int(0, a.count - 1)] }
    mutating func chance(_ p: Double) -> Bool { Double(next()) / 4294967296 < p }
    mutating func words(_ n: Int, _ m: Int = 5) -> String { (0..<n).map { _ in String(repeating: "x", count: int(1, m)) }.joined(separator: " ") }
}
let reset = "<!doctype html><style>body{margin:0;font:10px/1 'Vellumine Square'}</style>"

func layout(_ html: String, _ w: Double = 800, _ h: Double = 600) -> Document {
    let d = Document(html: reset + html, viewport: Viewport(width: w, height: h))
    d.layout()
    return d
}
/// x, y, width, height of the element with an id.
func box(_ d: Document, _ id: String) -> [Double] {
    guard let n = d.root.element(id: id), let b = d.bounds(of: n) else { return [] }
    return [b.x, b.y, b.width, b.height].map { ($0 * 1000).rounded() / 1000 }
}
func pixels(_ html: String, _ w: Double = 180, _ h: Double = 140) -> [UInt8] {
    Document(html: reset + html, viewport: Viewport(width: w, height: h)).png(fit: false).px
}
func at(_ p: [UInt8], _ x: Int, _ y: Int, _ w: Int = 180) -> [Int] { (0..<3).map { Int(p[(y * w + x) * 4 + $0]) } }
func dom(_ s: String) -> String { HTMLParser.parse(s).dump() }
