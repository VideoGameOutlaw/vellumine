/// Writes PDF 1.7 with embedded fonts, native gradients, transparency groups and compressed streams.
final class PDFWriter {
    private var objects: [[UInt8]?] = [nil]
    private(set) var pages: [Int] = []
    private var fonts: [ObjectIdentifier: FontUse] = [:]
    private final class FontUse { let font: Font, name: String, object: Int; var used: [Int: UInt32] = [:]; init(_ f: Font, _ n: String, _ o: Int) { font = f; name = n; object = o } }
    private let pagesObject: Int

    init() { pagesObject = 1; objects.append(nil) }
    func reserve() -> Int { objects.append(nil); return objects.count - 1 }
    func set(_ i: Int, _ s: String) { objects[i] = Array(s.utf8) }
    func add(_ s: String) -> Int { let i = reserve(); set(i, s); return i }
    func stream(_ dict: String, _ data: [UInt8], into i: Int? = nil) -> Int {
        let k = i ?? reserve(), z = Deflate.compress(data)
        objects[k] = Array("<< \(dict) /Filter /FlateDecode /Length \(z.count) >>\nstream\n".utf8) + z + Array("\nendstream".utf8)
        return k
    }
    /// The resource name and object of a font, recording the glyphs that are used.
    func use(_ f: Font, _ glyphs: [(id: Int, ch: UInt32)]) -> (String, Int) {
        let k = ObjectIdentifier(f)
        if fonts[k] == nil { fonts[k] = FontUse(f, "F\(fonts.count + 1)", reserve()) }
        for g in glyphs where fonts[k]!.used[g.id] == nil { fonts[k]!.used[g.id] = g.ch }
        return (fonts[k]!.name, fonts[k]!.object)
    }
    func addPage(_ w: Double, _ h: Double, _ content: [UInt8], _ resources: String) {
        let c = stream("", content)
        pages.append(add("<< /Type /Page /Parent \(pagesObject) 0 R /MediaBox [0 0 \(fmt(w)) \(fmt(h))] /Contents \(c) 0 R /Resources << \(resources) >> >>"))
    }
    private func writeFonts() {
        func hex(_ v: Int) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, 4 - s.count)) + s }
        for (_, u) in fonts.sorted(by: { $0.value.object < $1.value.object }) {
            let f = u.font, k = 1000 / f.unitsPerEm
            let name = "VELLUM+" + f.family.filter { $0.isLetter || $0.isNumber } + (f.weight >= 600 ? "-Bold" : "") + (f.italic ? "-Slanted" : "")
            let file = stream("/Length1 \(f.data.count)", f.data)
            let desc = add("<< /Type /FontDescriptor /FontName /\(name) /Flags 4 /FontBBox [\(fmt(f.bbox.0 * k)) \(fmt(f.bbox.1 * k)) \(fmt(f.bbox.2 * k)) \(fmt(f.bbox.3 * k))] /ItalicAngle \(f.italic ? -12 : 0) /Ascent \(fmt(f.ascent * k)) /Descent \(fmt(-f.descent * k)) /CapHeight \(fmt(f.capHeight * k)) /StemV 80 /FontFile2 \(file) 0 R >>")
            let ids = u.used.keys.sorted()
            let w = ids.map { "\($0) [\(fmt(f.advances[$0] * k))]" }.joined(separator: " ")
            let cid = add("<< /Type /Font /Subtype /CIDFontType2 /BaseFont /\(name) /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor \(desc) 0 R /W [\(w)] /DW 1000 /CIDToGIDMap /Identity >>")
            var map = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
            for s in stride(from: 0, to: ids.count, by: 100) {
                let part = ids[s..<min(ids.count, s + 100)]
                map += "\(part.count) beginbfchar\n"
                for g in part { map += "<\(hex(g))> <\((Unicode.Scalar(u.used[g]!).map { String($0).utf16.map { hex(Int($0)) }.joined() }) ?? "FFFD")>\n" }
                map += "endbfchar\n"
            }
            map += "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
            let tu = stream("", Array(map.utf8))
            set(u.object, "<< /Type /Font /Subtype /Type0 /BaseFont /\(name) /Encoding /Identity-H /DescendantFonts [\(cid) 0 R] /ToUnicode \(tu) 0 R >>")
        }
    }
    func finish(title: String) -> [UInt8] {
        writeFonts()
        set(pagesObject, "<< /Type /Pages /Count \(pages.count) /Kids [\(pages.map { "\($0) 0 R" }.joined(separator: " "))] >>")
        let cat = add("<< /Type /Catalog /Pages \(pagesObject) 0 R >>")
        let hexTitle = "FEFF" + title.utf16.map { let s = String($0, radix: 16, uppercase: true); return String(repeating: "0", count: 4 - s.count) + s }.joined()
        let info = add("<< /Title <\(hexTitle)> /Producer (Vellumine) >>")
        var out = Array("%PDF-1.7\n%\u{E2}\u{E3}\n".utf8), offs: [Int] = []
        for i in 1..<objects.count {
            offs.append(out.count)
            out += Array("\(i) 0 obj\n".utf8) + (objects[i] ?? Array("null".utf8)) + Array("\nendobj\n".utf8)
        }
        let x = out.count
        var t = "xref\n0 \(objects.count)\n0000000000 65535 f \n"
        for o in offs { let s = String(o); t += String(repeating: "0", count: 10 - s.count) + s + " 00000 n \n" }
        t += "trailer\n<< /Size \(objects.count) /Root \(cat) 0 R /Info \(info) 0 R >>\nstartxref\n\(x)\n%%EOF\n"
        return out + Array(t.utf8)
    }
}

final class PDFCanvas: Canvas {
    let w: PDFWriter
    private final class Layer { var s = "", fonts: [String: Int] = [:], states: [String: Int] = [:], x: [String: Int] = [:], shadings: [String: Int] = [:] }
    private struct Pending { var layer: Layer; var opacity: Double; var blend: BlendMode; var matrix: Matrix }
    private var layer = Layer(), groups: [Pending] = []
    private var m: Matrix, stack: [Matrix] = []
    private var counter = 0
    let width: Double, height: Double
    init(_ w: PDFWriter, width: Double, height: Double) {
        self.w = w; self.width = width; self.height = height
        m = Matrix(a: 0.75, b: 0, c: 0, d: -0.75, e: 0, f: height * 0.75)
        layer.s += "\(mat(m)) cm\n"
    }
    private func mat(_ m: Matrix) -> String { [m.a, m.b, m.c, m.d, m.e, m.f].map { let r = ($0 * 1e5).rounded() / 1e5; return r == r.rounded() && abs(r) < 1e12 ? String(Int(r)) : plain(r) }.joined(separator: " ") }
    /// Numbers without an exponent.
    private func plain(_ v: Double) -> String { let s = String(v); return s.contains("e") ? "0" : s }
    private func next(_ p: String) -> String { counter += 1; return p + String(counter) }
    private func path(_ p: Path) -> String {
        var s = ""
        for o in p.ops {
            switch o {
            case .move(let x, let y): s += "\(fmt(x)) \(fmt(y)) m "
            case .line(let x, let y): s += "\(fmt(x)) \(fmt(y)) l "
            case .cubic(let a, let b, let c, let d, let x, let y): s += "\(fmt(a)) \(fmt(b)) \(fmt(c)) \(fmt(d)) \(fmt(x)) \(fmt(y)) c "
            case .close: s += "h "
            }
        }
        return s
    }
    func save() { stack.append(m); layer.s += "q\n" }
    func restore() { if let k = stack.popLast() { m = k; layer.s += "Q\n" } }
    func concat(_ k: Matrix) { m = m.concat(k); layer.s += "\(mat(k)) cm\n" }
    func clip(_ p: Path, evenOdd: Bool) { layer.s += path(p) + (evenOdd ? "W* n\n" : "W n\n") }
    private func state(_ dict: String) -> String {
        let n = "G" + String(layer.states.count + 1)
        layer.states[n] = w.add("<< /Type /ExtGState \(dict) >>")
        return n
    }
    private func rgb(_ c: RGBA) -> String { "\(fmt(c.r)) \(fmt(c.g)) \(fmt(c.b))" }
    func fill(_ p: Path, _ paint: Paint, evenOdd: Bool) {
        switch paint {
        case .color(let c):
            if c.a <= 0 { return }
            if c.a < 1 { layer.s += "q /\(state("/ca \(fmt(c.a))")) gs " }
            layer.s += "\(rgb(c)) rg \(path(p))\(evenOdd ? "f*" : "f")\n"
            if c.a < 1 { layer.s += "Q\n" }
        case .shader(let sh):
            save(); clip(p, evenOdd: evenOdd)
            if sh.opaque, !sh.repeating, let o = shading(sh) {
                let n = next("S")
                layer.shadings[n] = o.0
                if let k = o.1 { concat(k) }
                layer.s += "/\(n) sh\n"
            } else { let r = p.bounds; image(rasterise(sh, r), r) }
            restore()
        }
    }
    private func shading(_ s: Shader) -> (Int, Matrix?)? {
        var st = s.stops
        if st.isEmpty { return nil }
        if st[0].0 > 0 { st.insert((0, st[0].1), at: 0) }
        if st.last!.0 < 1 { st.append((1, st.last!.1)) }
        // Parts outside 0…1 are cut off by sampling there.
        if st[0].0 < 0 || st.last!.0 > 1 {
            let inner = st.filter { $0.0 > 0 && $0.0 < 1 }
            st = [(0, s.at(0))] + inner + [(1, s.at(1))]
        }
        var fns: [Int] = [], bounds: [String] = []
        for i in 1..<st.count {
            fns.append(w.add("<< /FunctionType 2 /Domain [0 1] /C0 [\(rgb(st[i - 1].1))] /C1 [\(rgb(st[i].1))] /N 1 >>"))
            if i < st.count - 1 { bounds.append(fmt(st[i].0)) }
        }
        let f = w.add("<< /FunctionType 3 /Domain [0 1] /Functions [\(fns.map { "\($0) 0 R" }.joined(separator: " "))] /Bounds [\(bounds.joined(separator: " "))] /Encode [\(fns.map { _ in "0 1" }.joined(separator: " "))] >>")
        switch s.kind {
        case .linear(let a, let b, let c, let d):
            return (w.add("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [\(fmt(a)) \(fmt(b)) \(fmt(c)) \(fmt(d))] /Function \(f) 0 R /Extend [true true] >>"), nil)
        case .radial(let x, let y, let rx, let ry):
            return (w.add("<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [0 0 0 0 0 1] /Function \(f) 0 R /Extend [true true] >>"), Matrix(a: rx, b: 0, c: 0, d: ry, e: x, f: y))
        case .conic: return nil
        }
    }
    func glyphs(_ r: GlyphRun) {
        let (n, o) = w.use(r.font, r.glyphs.map { ($0.id, $0.ch) })
        layer.fonts[n] = o
        if r.color.a < 1 { layer.s += "q /\(state("/ca \(fmt(r.color.a))")) gs " }
        layer.s += "BT \(rgb(r.color)) rg /\(n) \(fmt(r.size)) Tf\n"
        // Runs share one matrix; the gaps between advances and positions become kerns.
        var line = "", lx = 0.0, ly = Double.nan
        let k = r.size / r.font.unitsPerEm
        func hex(_ v: Int) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, 4 - s.count)) + s }
        func flush() { if !line.isEmpty { layer.s += "[\(line)] TJ\n"; line = "" } }
        for g in r.glyphs {
            if g.y != ly {
                flush()
                layer.s += "1 0 0 -1 \(fmt(g.x)) \(fmt(g.y)) Tm\n"
                lx = g.x; ly = g.y
            }
            let d = g.x - lx
            if abs(d) > 0.001 { line += " \(fmt(-d / r.size * 1000)) " }
            line += "<\(hex(g.id))>"
            lx = g.x + r.font.advances[g.id] * k
        }
        flush()
        layer.s += "ET\n"
        if r.color.a < 1 { layer.s += "Q\n" }
    }
    func image(_ b: Bitmap, _ r: Rect) {
        var rgb: [UInt8] = [], al: [UInt8] = []
        rgb.reserveCapacity(b.width * b.height * 3)
        for i in stride(from: 0, to: b.px.count, by: 4) { rgb += b.px[i..<(i + 3)]; al.append(b.px[i + 3]) }
        var mask = ""
        if al.contains(where: { $0 < 255 }) { mask = "/SMask \(w.stream("/Type /XObject /Subtype /Image /Width \(b.width) /Height \(b.height) /ColorSpace /DeviceGray /BitsPerComponent 8", al)) 0 R" }
        let n = next("I")
        layer.x[n] = w.stream("/Type /XObject /Subtype /Image /Width \(b.width) /Height \(b.height) /ColorSpace /DeviceRGB /BitsPerComponent 8 \(mask)", rgb)
        layer.s += "q \(fmt(r.w)) 0 0 \(fmt(-r.h)) \(fmt(r.x)) \(fmt(r.bottom)) cm /\(n) Do Q\n"
    }
    func blurred(_ p: Path, _ color: RGBA, sigma: Double, evenOdd: Bool) {
        if color.a <= 0 { return }
        if sigma < 0.1 { fill(p, .color(color), evenOdd: evenOdd); return }
        // PDF has no blur, so the shadow is a small image with a soft mask.
        let b = p.bounds, pad = sigma * 3 + 1
        let r = Rect(b.x - pad, b.y - pad, b.w + 2 * pad, b.h + 2 * pad), k = min(1, 1200 / max(r.w, r.h))
        let cv = RasterCanvas(width: max(1, Int((r.w * k).rounded(.up))), height: max(1, Int((r.h * k).rounded(.up))), scale: k, background: .clear)
        cv.concat(.translate(-r.x, -r.y))
        cv.blurred(p, RGBA(color.r, color.g, color.b, color.a), sigma: sigma, evenOdd: evenOdd)
        let bm = cv.bitmap()
        image(bm, Rect(r.x, r.y, Double(bm.width) / k, Double(bm.height) / k))
    }
    func beginGroup(opacity: Double, blend: BlendMode, filters: [FilterOp], color: RGBA) {
        var o = opacity
        for f in filters { if case .opacity(let k) = f { o *= k } }
        groups.append(Pending(layer: layer, opacity: o, blend: blend, matrix: m))
        layer = Layer()
        stack.append(m)
    }
    private func resources(_ l: Layer) -> String {
        func d(_ n: String, _ m: [String: Int]) -> String { m.isEmpty ? "" : "/\(n) << " + m.sorted { $0.key < $1.key }.map { "/\($0.key) \($0.value) 0 R" }.joined(separator: " ") + " >> " }
        return d("Font", l.fonts) + d("ExtGState", l.states) + d("XObject", l.x) + d("Shading", l.shadings)
    }
    func endGroup() {
        let g = groups.removeLast(), inner = layer
        _ = stack.popLast()
        m = g.matrix
        layer = g.layer
        // The form shares the coordinate system of its parent; its box covers the page.
        guard let inv = m.inverse else { return }
        let b = inv.bounds(Rect(0, 0, width * 0.75, height * 0.75))
        let o = w.stream("/Type /XObject /Subtype /Form /BBox [\(fmt(b.x)) \(fmt(b.y)) \(fmt(b.right)) \(fmt(b.bottom))] /Group << /S /Transparency /I true /CS /DeviceRGB >> /Resources << \(resources(inner)) >>", Array(inner.s.utf8))
        let n = next("X")
        layer.x[n] = o
        let bm = blend(g.blend)
        layer.s += "q /\(state("/ca \(fmt(g.opacity)) /BM /\(bm)")) gs /\(n) Do Q\n"
    }
    private func blend(_ b: BlendMode) -> String {
        b.rawValue.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
    func finishPage() { w.addPage(width * 0.75, height * 0.75, Array(layer.s.utf8), resources(layer)) }
}
