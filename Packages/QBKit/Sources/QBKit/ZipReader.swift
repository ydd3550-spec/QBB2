import Foundation
#if canImport(Compression)
import Compression
#endif

// QBB2-16: subtitle sites send zip files (SubSource always does). iOS has no public unzip, and the app has no zip
// dependency, so this small reader is enough for them: the central directory is read, "stored" entries are copied
// and "deflated" ones are inflated (Apple's Compression framework on the phone, the plain Swift inflater below
// everywhere else and as a fallback). No zip64, no encryption (subtitle zips never use them).

public enum ZipReader {
    public struct Entry: Sendable, Equatable {
        public let name: String
        public let method: UInt16
        public let compressedSize: Int
        public let size: Int
        public let localOffset: Int
    }

    public enum ZipError: Error { case notZip, unsupported, broken }

    /// The files in the zip (folders left out).
    public static func entries(_ data: Data) throws -> [Entry] {
        let b = [UInt8](data)
        guard b.count >= 22 else { throw ZipError.notZip }
        // End of central directory: the last 0x06054b50 within the last 64 KB + 22 bytes.
        var eocd = -1
        var i = b.count - 22
        let stop = max(0, b.count - 22 - 65_535)
        while i >= stop {
            if b[i] == 0x50, b[i + 1] == 0x4B, b[i + 2] == 0x05, b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notZip }
        let count = Int(u16(b, eocd + 10))
        var p = Int(u32(b, eocd + 16))
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(b, p) == 0x02014B50 else { throw ZipError.broken }
            let method = u16(b, p + 10)
            let csize = Int(u32(b, p + 20))
            let usize = Int(u32(b, p + 24))
            let nlen = Int(u16(b, p + 28)), xlen = Int(u16(b, p + 30)), clen = Int(u16(b, p + 32))
            let local = Int(u32(b, p + 42))
            guard p + 46 + nlen <= b.count else { throw ZipError.broken }
            let nameBytes = Array(b[(p + 46)..<(p + 46 + nlen)])
            let name = String(bytes: nameBytes, encoding: .utf8) ?? String(decoding: nameBytes, as: UTF8.self)
            if !name.hasSuffix("/") {
                out.append(Entry(name: name, method: method, compressedSize: csize, size: usize, localOffset: local))
            }
            p += 46 + nlen + xlen + clen
        }
        return out
    }

    /// One entry's bytes.
    public static func read(_ e: Entry, in data: Data) throws -> Data {
        let b = [UInt8](data)
        let p = e.localOffset
        guard p + 30 <= b.count, u32(b, p) == 0x04034B50 else { throw ZipError.broken }
        let start = p + 30 + Int(u16(b, p + 26)) + Int(u16(b, p + 28))
        guard start + e.compressedSize <= b.count else { throw ZipError.broken }
        let raw = Array(b[start..<(start + e.compressedSize)])
        switch e.method {
        case 0: return Data(raw)
        case 8:
            #if canImport(Compression)
            if let d = appleInflate(raw, size: e.size) { return d }
            #endif
            return Data(try Inflate.raw(raw, expected: e.size))
        default: throw ZipError.unsupported
        }
    }

    #if canImport(Compression)
    private static func appleInflate(_ raw: [UInt8], size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var out = [UInt8](repeating: 0, count: size)
        let n = raw.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                // COMPRESSION_ZLIB is raw deflate (RFC 1951), as zip stores it.
                compression_decode_buffer(dst.baseAddress!, size, src.baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? Data(out) : nil
    }
    #endif

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}

/// Raw deflate (RFC 1951) in plain Swift, after zlib's "puff".
public enum Inflate {
    public enum InflateError: Error { case broken }

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        init(lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offs = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offs[i] = offs[i - 1] + counts[i - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l != 0 {
                symbols[offs[l]] = s
                offs[l] += 1
            }
        }
    }

    private struct Bits {
        let src: [UInt8]
        var pos = 0
        var buf = 0
        var cnt = 0
        init(_ s: [UInt8]) { src = s }
        mutating func bits(_ need: Int) throws -> Int {
            var v = buf
            while cnt < need {
                guard pos < src.count else { throw InflateError.broken }
                v |= Int(src[pos]) << cnt
                pos += 1
                cnt += 8
            }
            buf = v >> need
            cnt -= need
            return v & ((1 << need) - 1)
        }
        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1..<16 {
                code |= try bits(1)
                let count = h.counts[len]
                if code - count < first { return h.symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw InflateError.broken
        }
    }

    private static let lbase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lext = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let dbase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                4097, 6145, 8193, 12289, 16385, 24577]
    private static let dext = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let fixed: (Huffman, Huffman) = {
        var l = [Int](repeating: 8, count: 288)
        for i in 144..<256 { l[i] = 9 }
        for i in 256..<280 { l[i] = 7 }
        return (Huffman(lengths: l), Huffman(lengths: [Int](repeating: 5, count: 30)))
    }()

    public static func raw(_ src: [UInt8], expected: Int = 0) throws -> [UInt8] {
        var s = Bits(src)
        var out: [UInt8] = []
        out.reserveCapacity(expected)
        var last = 0
        repeat {
            last = try s.bits(1)
            switch try s.bits(2) {
            case 0:
                s.buf = 0
                s.cnt = 0
                guard s.pos + 4 <= src.count else { throw InflateError.broken }
                let len = Int(src[s.pos]) | Int(src[s.pos + 1]) << 8
                s.pos += 4
                guard s.pos + len <= src.count else { throw InflateError.broken }
                out.append(contentsOf: src[s.pos..<(s.pos + len)])
                s.pos += len
            case 1:
                try codes(&s, &out, fixed.0, fixed.1)
            case 2:
                let nlen = try s.bits(5) + 257, ndist = try s.bits(5) + 1, ncode = try s.bits(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var lengths = [Int](repeating: 0, count: 19)
                for i in 0..<ncode { lengths[order[i]] = try s.bits(3) }
                let lencode = Huffman(lengths: lengths)
                var ll = [Int]()
                while ll.count < nlen + ndist {
                    let sym = try s.decode(lencode)
                    if sym < 16 { ll.append(sym); continue }
                    var len = 0, rep = 0
                    switch sym {
                    case 16:
                        guard let p = ll.last else { throw InflateError.broken }
                        len = p
                        rep = 3 + (try s.bits(2))
                    case 17: rep = 3 + (try s.bits(3))
                    default: rep = 11 + (try s.bits(7))
                    }
                    guard ll.count + rep <= nlen + ndist else { throw InflateError.broken }
                    ll += [Int](repeating: len, count: rep)
                }
                try codes(&s, &out, Huffman(lengths: Array(ll[0..<nlen])), Huffman(lengths: Array(ll[nlen...])))
            default:
                throw InflateError.broken
            }
        } while last == 0
        return out
    }

    private static func codes(_ s: inout Bits, _ out: inout [UInt8], _ lc: Huffman, _ dc: Huffman) throws {
        while true {
            var sym = try s.decode(lc)
            if sym < 256 { out.append(UInt8(sym)); continue }
            if sym == 256 { return }
            sym -= 257
            guard sym < 29 else { throw InflateError.broken }
            let len = lbase[sym] + (try s.bits(lext[sym]))
            let ds = try s.decode(dc)
            guard ds < 30 else { throw InflateError.broken }
            let dist = dbase[ds] + (try s.bits(dext[ds]))
            guard dist <= out.count else { throw InflateError.broken }
            let start = out.count - dist
            for k in 0..<len { out.append(out[start + k]) }
        }
    }
}
