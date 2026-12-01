import Foundation
import Vellumine

/// The command line program.
struct CommandLineTool {
    static let help = """
    vellumine: HTML and CSS to pixels, vectors and pages

      vellumine render PAGE.html -o OUT.png|OUT.svg [--width 1000] [--height 700] [--scale 2] [--viewport]
      vellumine pdf PAGE.html -o OUT.pdf [--screen] [--preview DIR] [--scale 1]
      vellumine boxes PAGE.html [--select "css selector"] [--width W]
      vellumine dom PAGE.html
      vellumine inspect PAGE.html -o OUT.svg [--width W]
      vellumine font OUT.ttf
      vellumine batch FILE.jsonl

    Fonts are read from --fonts DIR (TrueType). Without it, the fonts directory next to the page, above it or in the
    working directory is used. Pages refer to fonts by family name; sans-serif and serif name the Inkwright families.

    """
    private var options: [String: String] = [:], args: [String] = []

    static func run(_ a: [String]) -> Int32 {
        guard let cmd = a.first, cmd != "help", cmd != "--help" else { print(help); return a.isEmpty ? 2 : 0 }
        var t = Self()
        var i = 1
        let flags: Set<String> = ["--viewport", "--screen"]
        while i < a.count {
            if flags.contains(a[i]) { t.options[a[i]] = "1" } else if a[i] == "-o" || a[i].hasPrefix("--") {
                guard i + 1 < a.count else { return fail("\(a[i]) needs a value") }
                t.options[a[i] == "-o" ? "--out" : a[i]] = a[i + 1]; i += 1
            } else { t.args.append(a[i]) }
            i += 1
        }
        guard let first = t.args.first else { return fail("missing file") }
        switch cmd {
        case "batch": return batch(first)
        case "font": return write(Data(SquareFont.bytes()), first)
        case "render", "pdf", "boxes", "dom", "inspect":
            guard let d = FileManager.default.contents(atPath: first) else { return fail("cannot read \(first)") }
            return t.page(cmd, String(decoding: d, as: UTF8.self), first)
        default: return fail("unknown command \(cmd)")
        }
    }
    static func fail(_ s: String) -> Int32 { FileHandle.standardError.write(Data("vellumine: \(s)\n".utf8)); return 1 }
    static func write(_ d: Data, _ path: String) -> Int32 {
        do { try d.write(to: URL(fileURLWithPath: path)); return 0 } catch { return fail("cannot write \(path)") }
    }

    private func fonts(_ page: String) -> FontSet {
        var set = FontSet()
        let dir = URL(fileURLWithPath: page).deletingLastPathComponent()
        let tries = options["--fonts"].map { [URL(fileURLWithPath: $0)] }
            ?? [dir.appendingPathComponent("fonts"), dir.deletingLastPathComponent().appendingPathComponent("fonts"), URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("fonts")]
        for t in tries {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: t.path) else { continue }
            for f in files.sorted() where f.hasSuffix(".ttf") {
                guard let d = FileManager.default.contents(atPath: t.appendingPathComponent(f).path) else { continue }
                let base = String(f.dropLast(4)), parts = base.split(separator: "-")
                if base == "VellumineSquare" { continue }
                let style = parts.count > 1 ? String(parts[1]) : "Regular"
                // InkwrightSans becomes Inkwright Sans.
                var name = ""
                for ch in parts[0] { if ch.isUppercase, !name.isEmpty { name += " " }; name.append(ch) }
                if let font = Font(data: [UInt8](d), family: name, weight: style.contains("Bold") ? 700 : 400, italic: style.contains("Slanted") || style.contains("Italic")) { set.add(font) }
            }
            break
        }
        if set.fonts.contains(where: { $0.family == "Inkwright Serif" }) {
            set.aliases = ["serif": "Inkwright Serif", "sans-serif": "Inkwright Sans", "system-ui": "Inkwright Sans", "monospace": "Inkwright Sans", "default": "Inkwright Serif"]
        }
        return set
    }
    private func images(_ page: String) -> (String) -> Bitmap? {
        let dir = URL(fileURLWithPath: page).deletingLastPathComponent()
        return { u in
            if u.hasPrefix("data:") {
                guard let c = u.firstIndex(of: ","), let d = Data(base64Encoded: String(u[u.index(after: c)...])) else { return nil }
                return PNG.decode([UInt8](d))
            }
            if u.contains("://") { return nil }
            return FileManager.default.contents(atPath: dir.appendingPathComponent(u).path).flatMap { PNG.decode([UInt8]($0)) }
        }
    }
    private func page(_ cmd: String, _ html: String, _ path: String) -> Int32 {
        if cmd == "dom" { print(HTMLParser.parse(html).dump(), terminator: ""); return 0 }
        func num(_ k: String, _ d: Double) -> Double { options[k].flatMap { Double($0) }.map { max(0.05, min(20000, $0)) } ?? d }
        let scale = num("--scale", 1), title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        if cmd == "pdf", options["--screen"] == nil {
            guard let out = options["--out"] else { return Self.fail("missing -o") }
            let p = PagedDocument(html: html, fonts: fonts(path), images: images(path))
            p.layout()
            if let dir = options["--preview"] {
                for k in 0..<p.pageCount { if Self.write(Data(PNG.encode(p.png(page: k, scale: scale))), "\(dir)/page\(k + 1).png") != 0 { return 1 } }
            }
            return Self.write(Data(p.pdf(title: title)), out)
        }
        let d = Document(html: html, viewport: Viewport(width: num("--width", 1000), height: num("--height", 700)), fonts: fonts(path), images: images(path))
        d.layout()
        let fit = options["--viewport"] == nil
        if cmd == "boxes" {
            for n in d.selectAll(options["--select"] ?? "body *") {
                guard let b = d.bounds(of: n) else { continue }
                print("\(n.name)\(n.id.map { "#" + $0 } ?? "")\t\(Self.js(b.x))\t\(Self.js(b.y))\t\(Self.js(b.width))\t\(Self.js(b.height))")
            }
            return 0
        }
        guard let out = options["--out"] else { return Self.fail("missing -o") }
        if cmd == "inspect" { return Self.write(Data(d.svg(fit: fit, inspect: true).utf8), out) }
        if cmd == "pdf" { return Self.write(Data(d.pdf(title: title, fit: fit)), out) }
        if out.hasSuffix(".svg") { return Self.write(Data(d.svg(fit: fit).utf8), out) }
        return Self.write(Data(PNG.encode(d.png(scale: scale, fit: fit))), out)
    }

    static func js(_ d: Double) -> String { let r = (d * 1000).rounded() / 1000; return r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r) }
    /// One JSON document per line: {"html":…,"w":…,"h":…} in, an array of boxes out. With "dom" the tree is printed instead.
    static func batch(_ path: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: path) else { return fail("cannot read \(path)") }
        for line in data.split(separator: 10) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let html = o["html"] as? String else { continue }
            if o["dom"] != nil {
                guard let j = try? JSONSerialization.data(withJSONObject: [HTMLParser.parse(html).dump()]) else { continue }
                print(String(decoding: j, as: UTF8.self)); continue
            }
            let d = Document(html: html, viewport: Viewport(width: (o["w"] as? Double) ?? 800, height: (o["h"] as? Double) ?? 600))
            d.layout()
            let out = d.selectAll("[data-t]").map { n -> String in
                let b = d.bounds(of: n) ?? .init(x: 0, y: 0, width: 0, height: 0)
                return "[\"\(n.attr("data-t")!)\",\(js(b.x)),\(js(b.y)),\(js(b.width)),\(js(b.height))]"
            }
            print("[" + out.joined(separator: ",") + "]")
        }
        return 0
    }
}
