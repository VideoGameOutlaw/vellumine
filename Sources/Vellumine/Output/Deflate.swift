/// DEFLATE with LZ77 and dynamic Huffman codes, and the matching decoder.
enum Deflate {
    private static let lenBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lenExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let lenCode: [UInt8] = {
        var t = [UInt8](repeating: 0, count: 259)
        for l in 3...258 { var c = 28; while lenBase[c] > l { c -= 1 }; t[l] = UInt8(c) }
        return t
    }()
    private static func distCode(_ d: Int) -> Int { var lo = 0, hi = 30; while hi - lo > 1 { let m = (lo + hi) / 2; if distBase[m] <= d { lo = m } else { hi = m } }; return lo }

    private struct Bits {
        var out: [UInt8] = [], acc: UInt64 = 0, n = 0
        mutating func put(_ v: Int, _ c: Int) {
            acc |= UInt64(v) << UInt64(n); n += c
            while n >= 8 { out.append(UInt8(acc & 255)); acc >>= 8; n -= 8 }
        }
        mutating func flush() { if n > 0 { out.append(UInt8(acc & 255)); acc = 0; n = 0 } }
    }
    /// Length limited code lengths: Huffman, then flattening when the limit is passed.
    private static func lengths(_ freq: [Int], _ limit: Int) -> [Int] {
        var f = freq
        while true {
            var heap = f.indices.filter { f[$0] > 0 }.map { (f[$0], [$0]) }
            var len = [Int](repeating: 0, count: f.count)
            if heap.isEmpty { return len }
            if heap.count == 1 { len[heap[0].1[0]] = 1; return len }
            heap.sort { $0.0 > $1.0 }
            while heap.count > 1 {
                let a = heap.removeLast(), b = heap.removeLast()
                for i in a.1 { len[i] += 1 }
                for i in b.1 { len[i] += 1 }
                let m = (a.0 + b.0, a.1 + b.1)
                var lo = 0, hi = heap.count
                while lo < hi { let k = (lo + hi) / 2; if heap[k].0 >= m.0 { lo = k + 1 } else { hi = k } }
                heap.insert(m, at: lo)
            }
            if len.max()! <= limit { return len }
            f = f.map { $0 > 0 ? ($0 + 1) / 2 + 1 : 0 }
        }
    }
    private static func codes(_ len: [Int]) -> [Int] {
        var count = [Int](repeating: 0, count: 16), next = count
        for l in len where l > 0 { count[l] += 1 }
        var c = 0
        for b in 1..<16 { c = (c + (b > 1 ? count[b - 1] : 0)) << 1; next[b] = c }
        return len.map { l in
            if l == 0 { return 0 }
            var v = next[l], r = 0
            next[l] += 1
            for _ in 0..<l { r = r << 1 | v & 1; v >>= 1 }
            return r
        }
    }

    static func compress(_ d: [UInt8]) -> [UInt8] {
        var bits = Bits()
        bits.out = [0x78, 0x9C]
        let n = d.count, hsize = 1 << 15
        var head = [Int32](repeating: -1, count: hsize), prev = [Int32](repeating: -1, count: max(1, n))
        func hash(_ i: Int) -> Int { (Int(d[i]) << 10 ^ Int(d[i + 1]) << 5 ^ Int(d[i + 2])) & (hsize - 1) }
        var i = 0
        repeat {
            // One block per 64K symbols.
            var syms: [(Int, Int)] = []
            while i < n && syms.count < 65536 {
                var best = 0, dist = 0
                if i + 2 < n {
                    let h = hash(i)
                    var p = Int(head[h]), chain = 48
                    while p >= 0 && i - p <= 32768 && chain > 0 {
                        if best == 0 || (i + best < n && d[p + best] == d[i + best]) {
                            var l = 0
                            while l < 258 && i + l < n && d[p + l] == d[i + l] { l += 1 }
                            if l > best { best = l; dist = i - p; if l == 258 { break } }
                        }
                        p = Int(prev[p]); chain -= 1
                    }
                    prev[i] = head[h]; head[h] = Int32(i)
                }
                if best >= 3 {
                    syms.append((best, dist))
                    for k in 1..<best where i + k + 2 < n { let h = hash(i + k); prev[i + k] = head[h]; head[h] = Int32(i + k) }
                    i += best
                } else { syms.append((-Int(d[i]) - 1, 0)); i += 1 }
            }
            block(&bits, syms, last: i >= n)
        } while i < n
        bits.flush()
        var a: UInt32 = 1, b: UInt32 = 0
        for x in d { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        let ad = b << 16 | a
        return bits.out + [UInt8(ad >> 24), UInt8(ad >> 16 & 255), UInt8(ad >> 8 & 255), UInt8(ad & 255)]
    }
    private static func block(_ bits: inout Bits, _ syms: [(Int, Int)], last: Bool) {
        var lf = [Int](repeating: 0, count: 286), df = [Int](repeating: 0, count: 30)
        lf[256] = 1
        for (a, b) in syms { if a < 0 { lf[-a - 1] += 1 } else { lf[257 + Int(lenCode[a])] += 1; df[distCode(b)] += 1 } }
        if df.allSatisfy({ $0 == 0 }) { df[0] = 1 }
        let ll = lengths(lf, 15), dl = lengths(df, 15), lc = codes(ll), dc = codes(dl)
        let hl = max(257, (ll.lastIndex { $0 > 0 } ?? 256) + 1), hd = max(1, (dl.lastIndex { $0 > 0 } ?? 0) + 1)
        // Code lengths, run length coded.
        let all = Array(ll[..<hl]) + Array(dl[..<hd])
        var rle: [(Int, Int, Int)] = [], k = 0
        while k < all.count {
            var r = 1
            while k + r < all.count && all[k + r] == all[k] { r += 1 }
            if all[k] == 0 && r >= 3 { let m = min(r, 138); rle.append(m <= 10 ? (17, m - 3, 3) : (18, m - 11, 7)); k += m } else if all[k] != 0 && r >= 4 { rle.append((all[k], 0, 0)); let m = min(r - 1, 6); rle.append((16, m - 3, 2)); k += 1 + m } else { rle.append((all[k], 0, 0)); k += 1 }
        }
        var cf = [Int](repeating: 0, count: 19)
        for r in rle { cf[r.0] += 1 }
        let cl = lengths(cf, 7), cc = codes(cl)
        let hc = max(4, (order.lastIndex { cl[$0] > 0 } ?? 3) + 1)
        bits.put(last ? 1 : 0, 1); bits.put(2, 2)
        bits.put(hl - 257, 5); bits.put(hd - 1, 5); bits.put(hc - 4, 4)
        for i in 0..<hc { bits.put(cl[order[i]], 3) }
        for r in rle { bits.put(cc[r.0], cl[r.0]); if r.2 > 0 { bits.put(r.1, r.2) } }
        for (a, b) in syms {
            if a < 0 { bits.put(lc[-a - 1], ll[-a - 1]); continue }
            let c = Int(lenCode[a]), e = distCode(b)
            bits.put(lc[257 + c], ll[257 + c])
            if lenExtra[c] > 0 { bits.put(a - lenBase[c], lenExtra[c]) }
            bits.put(dc[e], dl[e])
            if distExtra[e] > 0 { bits.put(b - distBase[e], distExtra[e]) }
        }
        bits.put(lc[256], ll[256])
    }

    /// Decodes a zlib stream. Returns nil when it is damaged or larger than the limit.
    static func decompress(_ d: [UInt8], limit: Int) -> [UInt8]? {
        var p = 16, out: [UInt8] = []
        func bit() -> Int { if p >> 3 >= d.count { p += 1; return -1 }; let v = Int(d[p >> 3] >> UInt8(p & 7)) & 1; p += 1; return v }
        func bitsN(_ n: Int) -> Int? { var v = 0; for i in 0..<n { let b = bit(); if b < 0 { return nil }; v |= b << i }; return v }
        struct Table { var count = [Int](repeating: 0, count: 16), sym: [Int] = [] }
        func table(_ l: [Int]) -> Table {
            var t = Table()
            for x in l where x > 0 { t.count[x] += 1 }
            for n in 1..<16 { for (i, x) in l.enumerated() where x == n { t.sym.append(i) } }
            return t
        }
        func decode(_ t: Table) -> Int? {
            var code = 0, first = 0, idx = 0
            for n in 1..<16 {
                let b = bit()
                if b < 0 { return nil }
                code |= b
                let c = t.count[n]
                if code - first < c { return t.sym[idx + code - first] }
                idx += c; first = (first + c) << 1; code <<= 1
            }
            return nil
        }
        if d.count < 6 || d[0] & 15 != 8 { return nil }
        while true {
            guard let last = bitsN(1), let type = bitsN(2) else { return nil }
            if type == 0 {
                p = (p + 7) & ~7
                let o = p >> 3
                guard o + 4 <= d.count else { return nil }
                let n = Int(d[o]) | Int(d[o + 1]) << 8
                guard o + 4 + n <= d.count, out.count + n <= limit else { return nil }
                out += d[(o + 4)..<(o + 4 + n)]
                p = (o + 4 + n) * 8
            } else if type == 1 || type == 2 {
                var lt: Table, dt: Table
                if type == 1 {
                    lt = table((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 }); dt = table([Int](repeating: 5, count: 30))
                } else {
                    guard let hl = bitsN(5), let hd = bitsN(5), let hc = bitsN(4) else { return nil }
                    var cl = [Int](repeating: 0, count: 19)
                    for i in 0..<(hc + 4) { guard let v = bitsN(3) else { return nil }; cl[order[i]] = v }
                    let ct = table(cl)
                    var l: [Int] = []
                    while l.count < hl + 257 + hd + 1 {
                        guard let s = decode(ct) else { return nil }
                        if s < 16 { l.append(s); continue }
                        guard let e = bitsN(s == 16 ? 2 : s == 17 ? 3 : 7) else { return nil }
                        if s == 16 { guard let z = l.last else { return nil }; l += [Int](repeating: z, count: e + 3) } else { l += [Int](repeating: 0, count: e + (s == 17 ? 3 : 11)) }
                    }
                    lt = table(Array(l[..<(hl + 257)])); dt = table(Array(l[(hl + 257)...]))
                }
                while true {
                    guard let s = decode(lt) else { return nil }
                    if s < 256 { out.append(UInt8(s)); if out.count > limit { return nil }; continue }
                    if s == 256 { break }
                    guard s - 257 < 29, let e = bitsN(lenExtra[s - 257]), let ds = decode(dt), ds < 30, let de = bitsN(distExtra[ds]) else { return nil }
                    let n = lenBase[s - 257] + e, dist = distBase[ds] + de
                    guard dist <= out.count, out.count + n <= limit else { return nil }
                    for _ in 0..<n { out.append(out[out.count - dist]) }
                }
            } else { return nil }
            if last == 1 { return out }
        }
    }
}

public enum PNG {
    private static let crcTable: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ c >> 1 : c >> 1 }
        return c
    }
    static func crc(_ d: some Sequence<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = crcTable[Int((c ^ UInt32(b)) & 255)] ^ c >> 8 }
        return c ^ 0xFFFFFFFF
    }
    private static func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }

    public static func encode(_ b: Bitmap) -> [UInt8] {
        func chunk(_ t: String, _ d: [UInt8]) -> [UInt8] { let body = Array(t.utf8) + d; return be(UInt32(d.count)) + body + be(crc(body)) }
        // Each row takes the filter with the smallest sum of absolute differences.
        let opaque = stride(from: 3, to: b.px.count, by: 4).allSatisfy { b.px[$0] == 255 }
        let bpp = opaque ? 3 : 4, stride0 = b.width * bpp
        var raw: [UInt8] = []
        raw.reserveCapacity((stride0 + 1) * b.height)
        var prev = [UInt8](repeating: 0, count: stride0)
        for y in 0..<b.height {
            var row = [UInt8](repeating: 0, count: stride0)
            for x in 0..<b.width { for c in 0..<bpp { row[x * bpp + c] = b.px[(y * b.width + x) * 4 + c] } }
            var best: [UInt8] = [], score = Int.max, type = 0
            for f in 0..<5 {
                var o = [UInt8](repeating: 0, count: stride0), sum = 0
                for i in 0..<stride0 {
                    let a = i >= bpp ? Int(row[i - bpp]) : 0, u = Int(prev[i]), q = i >= bpp ? Int(prev[i - bpp]) : 0
                    let p: Int
                    switch f { case 0: p = 0; case 1: p = a; case 2: p = u; case 3: p = (a + u) / 2
                    default: let e = a + u - q, pa = abs(e - a), pb = abs(e - u), pc = abs(e - q); p = pa <= pb && pa <= pc ? a : pb <= pc ? u : q }
                    let v = row[i] &- UInt8(p)
                    o[i] = v
                    sum += v < 128 ? Int(v) : 256 - Int(v)
                }
                if sum < score { score = sum; best = o; type = f }
            }
            raw.append(UInt8(type)); raw += best
            prev = row
        }
        let ihdr = be(UInt32(b.width)) + be(UInt32(b.height)) + [8, opaque ? 2 : 6, 0, 0, 0]
        return [137, 80, 78, 71, 13, 10, 26, 10] + chunk("IHDR", ihdr) + chunk("IDAT", Deflate.compress(raw)) + chunk("IEND", [])
    }
    /// Decodes 8 bit greyscale, RGB, palette and RGBA images without interlacing.
    public static func decode(_ d: [UInt8]) -> Bitmap? {
        guard d.count > 33, Array(d[0..<8]) == [137, 80, 78, 71, 13, 10, 26, 10] else { return nil }
        func u32(_ o: Int) -> Int { Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]) }
        var p = 8, w = 0, h = 0, type = 0, idat: [UInt8] = [], pal: [UInt8] = [], trns: [UInt8] = []
        while p + 12 <= d.count {
            let n = u32(p)
            guard n >= 0, p + 12 + n <= d.count else { return nil }
            let body = d[(p + 8)..<(p + 8 + n)]
            switch String(decoding: d[(p + 4)..<(p + 8)], as: UTF8.self) {
            case "IHDR":
                guard n >= 13 else { return nil }
                w = u32(p + 8); h = u32(p + 12); type = Int(d[p + 17])
                guard d[p + 16] == 8, d[p + 20] == 0, w > 0, h > 0, w <= 20000, h <= 20000, w * h <= 60_000_000 else { return nil }
            case "IDAT": idat += body
            case "PLTE": pal = Array(body)
            case "tRNS": trns = Array(body)
            default: break
            }
            p += 12 + n
        }
        guard let ch = [0: 1, 2: 3, 3: 1, 4: 2, 6: 4][type], w > 0 else { return nil }
        let st = w * ch
        guard let raw = Deflate.decompress(idat, limit: (st + 1) * h + 64), raw.count >= (st + 1) * h else { return nil }
        var out = [UInt8](repeating: 255, count: w * h * 4), prev = [UInt8](repeating: 0, count: st)
        for y in 0..<h {
            let o = y * (st + 1), f = raw[o]
            var row = Array(raw[(o + 1)..<(o + 1 + st)])
            for i in 0..<st {
                let a = i >= ch ? Int(row[i - ch]) : 0, u = Int(prev[i]), q = i >= ch ? Int(prev[i - ch]) : 0
                let v: Int
                switch f { case 0: v = 0; case 1: v = a; case 2: v = u; case 3: v = (a + u) / 2
                default: let e = a + u - q, pa = abs(e - a), pb = abs(e - u), pc = abs(e - q); v = pa <= pb && pa <= pc ? a : pb <= pc ? u : q }
                row[i] = row[i] &+ UInt8(v)
            }
            for x in 0..<w {
                let t = (y * w + x) * 4, s = x * ch
                switch type {
                case 0: out[t] = row[s]; out[t + 1] = row[s]; out[t + 2] = row[s]
                case 4: out[t] = row[s]; out[t + 1] = row[s]; out[t + 2] = row[s]; out[t + 3] = row[s + 1]
                case 3: let k = Int(row[s]) * 3; if k + 2 < pal.count { out[t] = pal[k]; out[t + 1] = pal[k + 1]; out[t + 2] = pal[k + 2] }; if Int(row[s]) < trns.count { out[t + 3] = trns[Int(row[s])] }
                default: for c in 0..<ch { out[t + c] = row[s + c] }
                }
            }
            prev = row
        }
        return Bitmap(width: w, height: h, px: out)
    }
}
