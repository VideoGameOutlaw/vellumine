import Testing
@testable import Vellumine

@Suite struct UnicodeTests {
    /// Break positions as offsets.
    func breaks(_ s: String) -> [Int] {
        let u = s.unicodeScalars.map(\.value)
        return LineBreaker.breaks(u).enumerated().filter { $0.element != .no }.map(\.offset)
    }
    @Test(arguments: [("hello world", [6, 11]), ("a-b", [2, 3]), ("can't (stop) now", [6, 13, 16]), ("$1,234.50 x", [10, 11]), ("a\u{A0}b c", [4, 5]), ("a\u{200B}b", [2, 3]), ("日本語", [1, 2, 3]), ("日本。", [1, 3]), ("x\ny", [2, 3]), ("e\u{301}e", [3]), ("1-2", [3]), ("\"a\" b", [4, 5])])
    func uax14(_ s: String, _ want: [Int]) { #expect(breaks(s) == want) }

    /// Levels by the rules of UAX 9, worked by hand.
    @Test func bidiLevels() {
        func lv(_ s: String, _ b: Int) -> [Int] { Bidi.levels(s.unicodeScalars.map(\.value), base: b) }
        #expect(lv("ab אב cd", 0) == [0, 0, 0, 1, 1, 0, 0, 0])
        #expect(lv("ab אב cd", 1) == [2, 2, 1, 1, 1, 1, 2, 2])
        #expect(lv("א12", 0) == [1, 2, 2])
        #expect(lv("א(b)ג", 1) == [1, 1, 2, 1, 1])
        #expect(lv("a(א)b", 0) == [0, 0, 1, 0, 0])
        #expect(lv("\u{2067}a\u{2069}b", 0) == [0, 2, 0, 0])
        #expect(lv("\u{202E}ab\u{202C}c", 0)[1...2] == [1, 1])
        #expect(Bidi.order([0, 1, 1, 2, 2, 1, 0]) == [0, 5, 3, 4, 2, 1, 6])
    }
    @Test func reorderedBoxes() {
        let d = layout("<div style='width:100px'>ab <span id=s>אב</span> <span id=t>גד</span></div>")
        // The two right-to-left words swap places.
        #expect(box(d, "t")[0] == 30)
        #expect(box(d, "s")[0] == 60)
    }
    @Test func squareFont() {
        let f = SquareFont.font
        #expect(f.unitsPerEm == 1000 && f.ascent == 800 && f.descent == 200)
        for c: UInt32 in [0x41, 0x7E, 0x5D0, 0x780, 0x4E00, 0xFFEF] { #expect(f.advances[f.glyph(c)] == 1000 && f.outlines[f.glyph(c)].ops.count == 6) }
        #expect(f.advances[f.glyph(0x200B)] == 0 && f.outlines[f.glyph(32)].ops.isEmpty)
        #expect(Font(data: Array(SquareFont.bytes().prefix(200)), family: "x") == nil)
    }
}
