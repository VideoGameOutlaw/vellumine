enum Outer: Sendable { case block, inline, none, contents, rowGroup, headerGroup, footerGroup, row, cell, column, columnGroup, caption }
enum Inner: Sendable { case flow, flowRoot, flex, grid, table }
struct Display: Equatable, Sendable {
    var outer: Outer, inner: Inner, listItem = false
    static let inline = Display(outer: .inline, inner: .flow), block = Display(outer: .block, inner: .flow), none = Display(outer: .none, inner: .flow)
    var isInternalTable: Bool { switch outer { case .rowGroup, .headerGroup, .footerGroup, .row, .cell, .column, .columnGroup, .caption: return true; default: return false } }
    var isRowGroup: Bool { outer == .rowGroup || outer == .headerGroup || outer == .footerGroup }
}
enum Position: String, Sendable { case `static`, relative, absolute, fixed, sticky }
enum FloatSide: String, Sendable { case none, left, right, footnote }
enum Clear: String, Sendable { case none, left, right, both }
enum Overflow: String, Sendable { case visible, hidden, scroll, auto, clip }
enum BorderStyle: String, Sendable { case none, hidden, dotted, dashed, solid, double, groove, ridge, inset, outset }
enum TextAlign: String, Sendable { case start, end, left, right, center, justify, matchParent = "match-parent", internalCenter = "-internal-center" }
enum WhiteSpace: String, Sendable { case normal, pre, nowrap, preWrap = "pre-wrap", preLine = "pre-line", breakSpaces = "break-spaces" }
enum Direction: String, Sendable { case ltr, rtl }
enum WritingMode: String, Sendable { case horizontal = "horizontal-tb", verticalRL = "vertical-rl", verticalLR = "vertical-lr" }
enum AlignKind: String, Sendable { case auto, normal, stretch, center, start, end, flexStart = "flex-start", flexEnd = "flex-end", selfStart = "self-start", selfEnd = "self-end", left, right,
    baseline, lastBaseline = "last-baseline", spaceBetween = "space-between", spaceAround = "space-around", spaceEvenly = "space-evenly" }
struct Align: Equatable, Sendable { var kind: AlignKind; var safe = false }
enum VAlign: Equatable, Sendable { case baseline, sub, `super`, textTop, textBottom, middle, top, bottom, len(Len) }
enum LineHeight: Equatable, Sendable { case normal, number(Double), px(Double) }
enum BlendMode: String, Sendable { case normal, multiply, screen, overlay, darken, lighten, colorDodge = "color-dodge", colorBurn = "color-burn", hardLight = "hard-light",
    softLight = "soft-light", difference, exclusion, hue, saturation, color, luminosity }
struct ColorStop: Equatable, Sendable { var color: CSSColor; var pos: Len?; var hint = false }
indirect enum Gradient: Equatable, Sendable {
    /// Angle in degrees, or a corner as a direction.
    case linear(angle: Double?, corner: (Int, Int)?, [ColorStop])
    case radial(circle: Bool, extent: String, size: (Len, Len)?, at: (Len, Len), [ColorStop])
    case conic(from: Double, at: (Len, Len), [ColorStop])
    static func == (a: Gradient, b: Gradient) -> Bool {
        switch (a, b) {
        case (.linear(let x, let y, let z), .linear(let u, let v, let w)): return x == u && y?.0 == v?.0 && y?.1 == v?.1 && z == w
        case (.radial(let a1, let b1, let c1, let d1, let e1), .radial(let a2, let b2, let c2, let d2, let e2)):
            return a1 == a2 && b1 == b2 && c1?.0 == c2?.0 && c1?.1 == c2?.1 && d1 == d2 && e1 == e2
        case (.conic(let a1, let b1, let c1), .conic(let a2, let b2, let c2)): return a1 == a2 && b1 == b2 && c1 == c2
        default: return false
        }
    }
}
enum ImageValue: Equatable, Sendable { case none, url(String), gradient(Gradient, repeating: Bool) }
enum BgSize: Equatable, Sendable { case cover, contain, size(Len, Len) }
enum RepeatKind: String, Sendable { case `repeat`, noRepeat = "no-repeat", space, round }
enum BoxArea: String, Sendable { case border = "border-box", padding = "padding-box", content = "content-box", text }
struct Shadow: Equatable, Sendable { var x = 0.0, y = 0.0, blur = 0.0, spread = 0.0, color = CSSColor.current, inset = false }
enum TransformOp: Equatable, Sendable { case translate(Len, Len), scale(Double, Double), rotate(Double), skew(Double, Double), matrix(Double, Double, Double, Double, Double, Double) }
enum FilterOp: Equatable, Sendable { case blur(Double), brightness(Double), contrast(Double), grayscale(Double), hue(Double), invert(Double), opacity(Double), saturate(Double), sepia(Double), drop(Shadow) }
enum ClipShape: Equatable, Sendable {
    case inset([Len], [Len]), circle(Len?, String, Len, Len), ellipse(Len?, Len?, Len, Len), polygon(evenOdd: Bool, [Len])
}
enum ContentItem: Equatable, Sendable { case text(String), attr(String), counter(String, String), counters(String, String, String), openQuote, closeQuote, string(String), noOpenQuote, noCloseQuote }
indirect enum TrackSize: Equatable, Sendable { case len(Len), fr(Double), minmax(TrackSize, TrackSize), fit(Len) }
enum TrackItem: Equatable, Sendable { case size(TrackSize), names([String]), rep(Int, [TrackItem]), autoFill([TrackItem]), autoFit([TrackItem]), subgrid }
enum GridLine: Equatable, Sendable { case auto, line(Int, String?), span(Int, String?) }
struct Edges<T: Equatable & Sendable>: Equatable, Sendable { var t: T, r: T, b: T, l: T; init(_ v: T) { t = v; r = v; b = v; l = v } }

/// The computed values of one element, shared until written.
@dynamicMemberLookup
struct ComputedStyle: Sendable {
    private final class Storage: @unchecked Sendable {
        var v: StyleValues
        init(_ v: StyleValues) { self.v = v }
    }
    private var storage: Storage
    private static let initial = Storage(StyleValues())
    init() { storage = Self.initial }

    var v: StyleValues {
        get { storage.v }
        _modify {
            if !isKnownUniquelyReferenced(&storage) { storage = Storage(storage.v) }
            yield &storage.v
        }
    }
    subscript<T>(dynamicMember k: KeyPath<StyleValues, T>) -> T { storage.v[keyPath: k] }
    subscript<T>(dynamicMember k: WritableKeyPath<StyleValues, T>) -> T {
        get { storage.v[keyPath: k] }
        _modify { yield &v[keyPath: k] }
    }
    /// The inherited group, read often enough to avoid the key path.
    var inh: StyleValues.Inherited {
        get { storage.v.inh }
        _modify { yield &v.inh }
    }
    var display: Display { get { storage.v.display } set { v.display = newValue } }
}

/// The values behind a `ComputedStyle`.
struct StyleValues: Sendable {
    /// Everything that inherits, copied as a whole from the parent.
    struct Inherited: Sendable {
        var color = RGBA.black
        var family = ["sans-serif"], fontSize = 16.0, weight = 400.0, italic = false, lineHeight = LineHeight.normal
        var textAlign = TextAlign.start, alignLast = "auto", indent = Len.zero, transform = "none", whiteSpace = WhiteSpace.normal
        var wordBreak = "normal", overflowWrap = "normal", lineBreak = "auto", letterSpacing = 0.0, wordSpacing = 0.0, direction = Direction.ltr, writingMode = WritingMode.horizontal
        var listType = "disc", listInside = false, visible = true, collapse = false, spacingH = 0.0, spacingV = 0.0, captionBottom = false, hideEmpty = false
        var orphans = 2, widows = 2, quotes: [String] = ["\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}"], tabSize = 8.0, textShadow: [Shadow] = []
        var textWrap = "wrap"
        var custom: [String: [CV]] = [:]
    }
    var inh = Inherited()

    var display = Display.inline, position = Position.static, float = FloatSide.none, clear = Clear.none
    var width = Len.auto, height = Len.auto, minW = Len.auto, minH = Len.auto, maxW = Len.none, maxH = Len.none, borderBox = false
    var aspect: Double?, aspectAuto = true
    var mT = Len.zero, mR = Len.zero, mB = Len.zero, mL = Len.zero, pT = Len.zero, pR = Len.zero, pB = Len.zero, pL = Len.zero
    var bwT = 3.0, bwR = 3.0, bwB = 3.0, bwL = 3.0
    var bsT = BorderStyle.none, bsR = BorderStyle.none, bsB = BorderStyle.none, bsL = BorderStyle.none
    var bcT = CSSColor.current, bcR = CSSColor.current, bcB = CSSColor.current, bcL = CSSColor.current
    var rTL: [Len] = [.zero, .zero], rTR: [Len] = [.zero, .zero], rBR: [Len] = [.zero, .zero], rBL: [Len] = [.zero, .zero]
    var top = Len.auto, right = Len.auto, bottom = Len.auto, left = Len.auto
    var z: Int?, overflowX = Overflow.visible, overflowY = Overflow.visible, valign = VAlign.baseline
    var flexDir = "row", flexWrap = "nowrap", grow = 0.0, shrink = 1.0, basis = Len.auto, basisContent = false, order = 0
    var alignItems = Align(kind: .normal), alignSelf = Align(kind: .auto), alignContent = Align(kind: .normal)
    var justifyItems = Align(kind: .normal), justifySelf = Align(kind: .auto), justifyContent = Align(kind: .normal)
    var rowGap = Len.normal, colGap = Len.normal
    var gridCols: [TrackItem] = [], gridRows: [TrackItem] = [], autoCols: [TrackSize] = [.len(.auto)], autoRows: [TrackSize] = [.len(.auto)]
    var gridFlow = "row", gridDense = false, areas: [[String]] = []
    var gcs = GridLine.auto, gce = GridLine.auto, grs = GridLine.auto, gre = GridLine.auto
    var tableFixed = false
    var colCount: Int?, colWidth = Len.auto, colFillBalance = true, colRuleW = 3.0, colRuleS = BorderStyle.none, colRuleC = CSSColor.current, colSpanAll = false
    var bgColor = CSSColor.rgba(.clear), bgImage: [ImageValue] = [.none], bgPosX: [Len] = [.pct(0)], bgPosY: [Len] = [.pct(0)], bgSize: [BgSize] = [.size(.auto, .auto)]
    var bgRepeat: [[RepeatKind]] = [[.repeat, .repeat]], bgOrigin: [BoxArea] = [.padding], bgClip: [BoxArea] = [.border], bgFixed: [Bool] = [false], bgBlend: [BlendMode] = [.normal]
    var boxShadow: [Shadow] = [], opacity = 1.0, transform: [TransformOp] = [], originX = Len.pct(50), originY = Len.pct(50)
    var filter: [FilterOp] = [], blend = BlendMode.normal, isolate = false, clipPath: ClipShape?
    var outlineW = 3.0, outlineS = BorderStyle.none, outlineC = CSSColor.current, outlineOff = 0.0
    var decoLine: Set<String> = [], decoStyle = "solid", decoColor = CSSColor.current, decoThick: Double?, underlineOff: Double?
    var content: [ContentItem]?, contentNone = false, counterReset: [(String, Int)] = [], counterInc: [(String, Int)] = [], counterSet: [(String, Int)] = [], stringSet: [(String, [ContentItem])] = []
    var breakBefore = "auto", breakAfter = "auto", breakInside = "auto", boxDecoClone = false, unicodeBidi = "normal"
    var objectFit = "fill", containerType = "normal", containerName = "", page = "auto"
    /// The display was inline before it was made a block.
    var wasInline = false

    var bT: Double { bsT == .none || bsT == .hidden ? 0 : bwT }
    var bR: Double { bsR == .none || bsR == .hidden ? 0 : bwR }
    var bB: Double { bsB == .none || bsB == .hidden ? 0 : bwB }
    var bL: Double { bsL == .none || bsL == .hidden ? 0 : bwL }
    var isOutOfFlow: Bool { position == .absolute || position == .fixed }
    var isFloating: Bool { (float == .left || float == .right) && !isOutOfFlow }
    var scrolls: Bool { overflowX != .visible && overflowX != .clip }
    var lineHeightPx: Double? {
        switch inh.lineHeight { case .normal: return nil; case .number(let n): return n * inh.fontSize; case .px(let p): return p }
    }
    var preserves: Bool { inh.whiteSpace == .pre || inh.whiteSpace == .preWrap || inh.whiteSpace == .breakSpaces }
    var keepsNewlines: Bool { preserves || inh.whiteSpace == .preLine }
    var wraps: Bool { inh.whiteSpace != .pre && inh.whiteSpace != .nowrap && inh.textWrap != "nowrap" }
    /// True when the element establishes a stacking context by itself.
    var stacks: Bool {
        (z != nil && position != .static) || position == .fixed || position == .sticky || opacity < 1 || !transform.isEmpty || !filter.isEmpty || blend != .normal || isolate || clipPath != nil
    }
    var isContainingBlockForAbs: Bool { position != .static || !transform.isEmpty || !filter.isEmpty }
    var isContainingBlockForFixed: Bool { !transform.isEmpty || !filter.isEmpty }
}
