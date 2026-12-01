import Testing
@testable import Vellumine

@Suite struct PaintTests {
    @Test func exactCoverage() {
        // A rectangle from 1.25 to 3.5 covers its border pixels by exactly the overlapping area.
        var b = CoverageBuffer(x0: 0, y0: 0, w: 6, h: 4)
        let r = Path.rect(Rect(1.25, 0.5, 2.25, 2))
        r.flatten(Matrix()) { b.line($0, $1, $2, $3) }
        let c = b.coverage(evenOdd: false)
        #expect(abs(c[1] - 0.375) < 1e-6 && abs(c[2] - 0.5) < 1e-6 && abs(c[6 + 1] - 0.75) < 1e-6 && abs(c[6 + 2] - 1) < 1e-6 && abs(c[6 + 3] - 0.5) < 1e-6 && abs(c[12 + 3] - 0.25) < 1e-6)
        var t = CoverageBuffer(x0: 0, y0: 0, w: 8, h: 8)
        Path.polygon([(0, 0), (8, 0), (0, 8)]).flatten(Matrix()) { t.line($0, $1, $2, $3) }
        let sum = t.coverage(evenOdd: false).reduce(0, +)
        #expect(abs(sum - 32) < 1e-4)
        // Circles: the area is right to the accuracy of the four arcs.
        var k = CoverageBuffer(x0: 0, y0: 0, w: 40, h: 40)
        Path.ellipse(20, 20, 15.3, 15.3).flatten(Matrix()) { k.line($0, $1, $2, $3) }
        #expect(abs(Double(k.coverage(evenOdd: false).reduce(0, +)) - .pi * 15.3 * 15.3) < 0.6)
    }
    @Test func clippedCoverage() {
        // Shapes that leave the buffer on every side match the same shape in a larger buffer.
        for s in 0..<60 {
            var r = RNG(s)
            let pts = (0..<r.int(3, 7)).map { _ in (Double(r.int(-200, 400)) / 10, Double(r.int(-200, 400)) / 10) }
            let p = Path.polygon(pts)
            var a = CoverageBuffer(x0: 3, y0: 2, w: 9, h: 11), b = CoverageBuffer(x0: -30, y0: -30, w: 90, h: 90)
            p.flatten(Matrix()) { a.line($0, $1, $2, $3); b.line($0, $1, $2, $3) }
            let x = a.coverage(evenOdd: false), y = b.coverage(evenOdd: false)
            for j in 0..<11 { for i in 0..<9 { #expect(abs(x[j * 9 + i] - y[(j + 32) * 90 + i + 33]) < 2e-3) } }
        }
    }
    @Test func stackingOrder() {
        let p = pixels("<div style='position:absolute;z-index:1;left:0;top:0;width:40px;height:40px;background:#00f'></div><div style='position:absolute;left:20px;top:0;width:40px;height:40px;background:#0f0'></div><div style='position:relative;z-index:-1;width:180px;height:60px;background:#f00'></div>")
        #expect(at(p, 30, 10) == [0, 0, 255] && at(p, 50, 10) == [0, 255, 0] && at(p, 70, 10) == [255, 0, 0])
        let f = pixels("<div style='float:left;width:30px;height:30px;background:#0f0'></div><div style='width:60px;height:30px;background:#f00'></div>")
        #expect(at(f, 10, 10) == [0, 255, 0] && at(f, 40, 10) == [255, 0, 0])
    }
    @Test func opacityAndBlend() {
        #expect(at(pixels("<div style='opacity:.5;width:20px;height:20px;background:#000'></div>"), 5, 5) == [128, 128, 128])
        // A group is flattened before its opacity applies.
        #expect(at(pixels("<div style='opacity:.5;width:20px;height:20px;background:#f00'><div style='height:20px;background:#00f'></div></div>"), 5, 5) == [128, 128, 255])
        #expect(at(pixels("<body style='background:#ff8000'><div style='mix-blend-mode:multiply;width:20px;height:20px;background:#80ff80'></div>"), 5, 5) == [128, 128, 0])
        #expect(at(pixels("<body style='background:#404040'><div style='mix-blend-mode:difference;width:20px;height:20px;background:#fff'></div>"), 5, 5) == [191, 191, 191])
    }
    @Test func gradients() {
        let l = pixels("<div style='width:100px;height:10px;background:linear-gradient(90deg,#000,#fff)'></div>")
        #expect(abs(at(l, 50, 5)[0] - 129) <= 1 && abs(at(l, 25, 5)[0] - 65) <= 1)
        let c = pixels("<div style='width:100px;height:100px;background:conic-gradient(#f00 25%,#0f0 0 50%,#00f 0)'></div>")
        #expect(at(c, 70, 30) == [255, 0, 0] && at(c, 70, 70) == [0, 255, 0] && at(c, 30, 50) == [0, 0, 255])
        let r = pixels("<div style='width:100px;height:100px;background:radial-gradient(circle closest-side,#f00 50%,#00f 0)'></div>")
        #expect(at(r, 60, 50) == [255, 0, 0] && at(r, 90, 50) == [0, 0, 255])
    }
    @Test func filters() {
        #expect(at(pixels("<div style='filter:invert(1);width:9px;height:9px;background:#f00'></div>"), 4, 4) == [0, 255, 255])
        let g = at(pixels("<div style='filter:grayscale(1);width:9px;height:9px;background:#0f0'></div>"), 4, 4)
        #expect(g[0] == g[1] && g[1] == g[2] && abs(g[0] - 182) <= 1)
        // A blur keeps the total amount of ink.
        let b = pixels("<div style='margin:50px;filter:blur(4px);width:20px;height:20px;background:#000'></div>")
        let ink = stride(from: 0, to: b.count, by: 4).reduce(0.0) { $0 + Double(255 - Int(b[$1])) / 255 }
        #expect(abs(ink - 400) < 8)
    }
    @Test func transformsAndClips() {
        let t = pixels("<div style='transform:translate(50px,20px) rotate(90deg);transform-origin:0 0;width:30px;height:10px;background:#f00'></div>")
        #expect(at(t, 45, 40) == [255, 0, 0] && at(t, 55, 25) == [255, 255, 255])
        let c = pixels("<div style='clip-path:circle(20px at 50px 50px);width:100px;height:100px;background:#f00'></div>")
        #expect(at(c, 50, 50) == [255, 0, 0] && at(c, 50, 75) == [255, 255, 255])
    }
    @Test func backgroundPlacement() {
        let p = pixels("<div style='width:100px;height:40px;background:linear-gradient(#f00,#f00) right 10px top 5px/20px 10px no-repeat'></div>")
        #expect(at(p, 75, 8) == [255, 0, 0] && at(p, 92, 8) == [255, 255, 255] && at(p, 75, 18) == [255, 255, 255])
        let s = pixels("<div style='width:100px;height:10px;background:linear-gradient(#f00,#f00) 0 0/30px 10px space'></div>")
        #expect(at(s, 32, 5) == [255, 255, 255] && at(s, 40, 5) == [255, 0, 0] && at(s, 99, 5) == [255, 0, 0])
    }
    @Test func pngRoundTrip() {
        for s in 0..<12 {
            var r = RNG(s)
            let w = r.int(1, 70), h = r.int(1, 40)
            let px = (0..<(w * h * 4)).map { i in s % 3 == 0 ? UInt8(i / 8 & 255) : UInt8(truncatingIfNeeded: r.next()) }
            let same = PNG.decode(PNG.encode(Bitmap(width: w, height: h, px: px)))?.px == px
            #expect(same)
        }
        #expect(PNG.crc(Array("123456789".utf8)) == 0xCBF43926)
    }
    @Test func deflateRoundTrip() {
        for s in 0..<30 {
            var r = RNG(s + 99)
            let n = r.int(0, 60000), k = r.int(1, 255)
            let d = (0..<n).map { _ in UInt8(r.int(0, k)) }
            let z = Deflate.compress(d)
            let same = Deflate.decompress(z, limit: n + 1) == d
            #expect(same)
            if n > 0 { let refused = Deflate.decompress(z, limit: n - 1) == nil; #expect(refused) }
            var bad = z
            bad[z.count / 2] ^= 0x55
            _ = Deflate.decompress(bad, limit: 100000)
        }
    }
    @Test func elementaryFunctions() {
        for i in -60...60 {
            let x = Double(i) * 0.173
            #expect(abs(Trig.sin(x) * Trig.sin(x) + Trig.cos(x) * Trig.cos(x) - 1) < 1e-10)
            #expect(abs(Trig.log(Trig.exp(x)) - x) < 1e-10)
            #expect(abs(Trig.tan(Trig.atan(x)) - x) < 1e-8)
        }
        #expect(abs(Trig.sin(.pi / 6) - 0.5) < 1e-12 && abs(Trig.atan(1) - .pi / 4) < 1e-14 && abs(Trig.exp(1) - 2.718281828459045) < 1e-13)
    }
}
