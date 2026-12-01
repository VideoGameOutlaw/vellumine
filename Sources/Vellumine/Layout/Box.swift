struct Rect: Equatable, Sendable {
    var x: Double, y: Double, w: Double, h: Double
    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    var right: Double { x + w }
    var bottom: Double { y + h }
    func union(_ o: Rect) -> Rect {
        let l = min(x, o.x), t = min(y, o.y)
        return Rect(l, t, max(right, o.right) - l, max(bottom, o.bottom) - t)
    }
    func intersect(_ o: Rect) -> Rect {
        let l = max(x, o.x), t = max(y, o.y)
        return Rect(l, t, max(0, min(right, o.right) - l), max(0, min(bottom, o.bottom) - t))
    }
    func moved(_ dx: Double, _ dy: Double) -> Rect { Rect(x + dx, y + dy, w, h) }
    func inset(_ t: Double, _ r: Double, _ b: Double, _ l: Double) -> Rect { Rect(x + l, y + t, max(0, w - l - r), max(0, h - t - b)) }
    var isEmpty: Bool { w <= 0 || h <= 0 }
}

/// A piece of a line.
struct LineFrag {
    enum Kind { case text(start: Int, end: Int, level: Int, hyphen: Bool), box, atomic }
    var kind: Kind
    var box: Box
    /// Relative to the block container. For boxes this is the border box.
    var rect: Rect
    var baseline = 0.0
    var first = true, last = true
    /// Extra width per justified space.
    var spaceExtra = 0.0
}
struct Line { var rect: Rect; var baseline: Double; var frags: [LineFrag]; var start: Int; var end: Int }

/// The inputs of an independent layout.
struct Space: Equatable {
    /// Inline size of the containing block, for percentages and filling.
    var cbW: Double
    /// Block size of the containing block when it is definite.
    var cbH: Double?
    /// Border box sizes imposed by the parent.
    var forceW: Double?, forceH: Double?
    /// Whether a forced height is definite for percentages of children.
    var forceHDefinite = true
    /// Shrink to fit instead of filling.
    var shrink = false
    /// 1: first pass over a table cell. 8: ignore the height properties, but not the aspect ratio. 9: ignore that too.
    var cellPass = 0
}

final class Box {
    enum Kind { case block, inline, text, br, replaced, marker }
    let kind: Kind
    let node: Node?
    let style: ComputedStyle
    var pseudo: String?
    var children: [Box] = []
    weak var parent: Box?
    /// The box that `x` and `y` are relative to.
    weak var offsetParent: Box?

    var x = 0.0, y = 0.0, w = 0.0, h = 0.0
    var mT = 0.0, mR = 0.0, mB = 0.0, mL = 0.0
    var bT = 0.0, bR = 0.0, bB = 0.0, bL = 0.0, pT = 0.0, pR = 0.0, pB = 0.0, pL = 0.0
    /// Content height that percentages of children resolve against.
    var percentH: Double?
    var relX = 0.0, relY = 0.0, absX = 0.0, absY = 0.0
    var baseline: Double?, lastBaseline: Double?
    var text: [UInt32] = []
    var lines: [Line] = [], inline: InlineData?
    /// Fragments of an inline box, relative to its block container.
    var frags: [Rect] = []
    // Block formatting state.
    var bfcX = 0.0, bfcY = 0.0, bfcResolved = true
    // Static position of an out of flow box.
    weak var staticParent: Box?
    var staticX = 0.0, staticY = 0.0, staticW = 0.0, staticH = 0.0, staticAlign = 0, staticAlignY = 0
    /// Grid area of an absolutely positioned grid child, relative to the grid's padding box.
    var oofArea: Rect?
    var gridLines: ([Double], [Double], Int, [Double], [Double], Int, Layouter.GridAxis, Layouter.GridAxis)?
    // Tables.
    var rowSpan = 1, colSpan = 1, cellRow = 0, cellCol = 0, collapsed: CollapsedBorders?
    var tableRules: [Rect4] = []
    var cellShift = 0.0, gridTop = 0.0, gridHeight = 0.0
    // Replaced content.
    var natural: (Double, Double)?, image: Bitmap?
    // Columns and pages.
    var flow: FlowInfo?, flowLength = 0.0
    /// The anonymous child of a multi-column container that holds its columns.
    var isColumnSet = false
    var markerText: String?, markerStyle: ComputedStyle?
    /// For inline boxes cut around a block: neighbouring pieces.
    var contPrev = false, contNext = false, continuations: [Box] = []
    weak var inlineParent: Box?
    var isAnonymous = false
    /// Depends on counters or quotes. `kept` boxes came from the build before.
    var ordinal = false, kept = false
    /// The display before an absolutely positioned box was made a block.
    var wasInline: Bool { style.wasInline }
    /// Height of the contents of a wrapping column flex container.
    var naturalH = 0.0
    var definiteRatioH = false, ratioHeight = false
    /// The anonymous child that holds vertical contents, laid out as if it were horizontal.
    var vertical: Box?
    // Caches.
    var dirty = true
    var cachedIntrinsic: (Double, Double)?
    var lastSpace: Space?
    var measure: [(Space, Double, Double, Double?, Double?)] = []

    init(_ kind: Kind, _ node: Node?, _ style: ComputedStyle) {
        self.kind = kind; self.node = node; self.style = style
        isInlineLevel = kind == .text || kind == .br || style.display.outer == .inline
    }
    let isInlineLevel: Bool
    var isOOF: Bool { kind != .text && style.isOutOfFlow }
    var isFloat: Bool { kind != .text && kind != .br && style.isFloating }
    /// Inline level and laid out as a unit.
    var isAtomic: Bool { isInlineLevel && (kind == .replaced || (kind == .block)) }
    var edgesW: Double { bL + pL + pR + bR }
    var edgesH: Double { bT + pT + pB + bB }
    var contentW: Double { max(0, w - edgesW) }
    var contentH: Double { max(0, h - edgesH) }
    var hasInlineContent: Bool { children.contains { $0.isInlineLevel && !$0.isOOF && !$0.isFloat } }
    /// Establishes an independent formatting context.
    var isRoot: Bool {
        if kind == .replaced || parent == nil || isColumnSet || vertical != nil { return true }
        if style.display.inner != .flow || isFloat || isOOF { return true }
        if style.scrolls { return true }
        if style.colCount != nil || !style.colWidth.isAuto || style.colSpanAll { return true }
        if style.containerType != "normal" { return true }
        if style.display.outer == .cell || style.display.outer == .caption || style.display.outer == .inline && kind == .block { return true }
        if let p = parent, p.style.display.inner == .flex || p.style.display.inner == .grid { return true }
        return false
    }
    func append(_ c: Box) { c.parent = self; children.append(c) }
    var borderRect: Rect { Rect(absX, absY, w, h) }
    var paddingRect: Rect { borderRect.inset(bT, bR, bB, bL) }
    var contentRect: Rect { paddingRect.inset(pT, pR, pB, pL) }
    func walk(_ f: (Box) -> Void) { f(self); for c in children { c.walk(f) } }
}
struct Rect4 { var rect: Rect; var style: BorderStyle; var color: RGBA; var horizontal: Bool }
struct CollapsedBorders { var t = 0.0, r = 0.0, b = 0.0, l = 0.0 }

/// How a box's content is cut into columns or pages.
struct FlowInfo {
    var height: Double, width: Double, gap: Double, count: Int
    var top: Double, left: Double
    var isPage = false
    /// Space kept free at the foot of each page for footnotes.
    var reserved: [Int: Double] = [:]
}

/// A raster image with 8 bit straight alpha.
public final class Bitmap: @unchecked Sendable {
    public let width: Int, height: Int
    public var px: [UInt8]
    public init(width: Int, height: Int, px: [UInt8]) { self.width = width; self.height = height; self.px = px }
}
