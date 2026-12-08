import Foundation

// Subtitles drawn by the app itself (QBB2-9): files from the subtitles add-ons he added are read here (SRT and
// WebVTT, any common encoding), and the player shows the line for the current second with his size, style and
// timing. The file's own tracks are still drawn by VLC (only the timing applies to those).

/// One subtitle line on screen from `start` to `end` (seconds of the film).
public struct SubtitleCue: Hashable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start; self.end = end; self.text = text
    }
}

/// Reads SRT and WebVTT text. Broken blocks are skipped; formatting tags ({\an8}, <i>, <font>) are removed.
public enum SubtitleParser {
    public static func parse(_ raw: String) -> [SubtitleCue] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // QBB2-16: SubStation Alpha (.ass / .ssa), common for Arabic subtitles of Turkish series.
        if text.contains("Dialogue:"), text.lowercased().contains("[events]") { return parseASS(text) }
        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
            guard let at = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[at].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = time(parts[0]),
                  let end = time(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "") else { continue }
            let body = lines[(at + 1)...]
                .map { clean($0) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            guard !body.isEmpty, end > start else { continue }
            cues.append(SubtitleCue(start: start, end: end, text: body))
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// QBB2-16: the [Events] lines of an .ass/.ssa file: the Format line says where Start, End and Text are (Text is
    /// always last and may hold commas); override tags {\...} are removed, \N is a new line.
    static func parseASS(_ text: String) -> [SubtitleCue] {
        var startAt = 1, endAt = 2, fields = 10
        var cues: [SubtitleCue] = []
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.lowercased().hasPrefix("format:"), l.lowercased().contains("text") {
                let names = l.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                fields = names.count
                startAt = names.firstIndex(of: "start") ?? 1
                endAt = names.firstIndex(of: "end") ?? 2
                continue
            }
            guard l.hasPrefix("Dialogue:") else { continue }
            let parts = l.dropFirst(9).split(separator: ",", maxSplits: max(1, fields - 1), omittingEmptySubsequences: false)
                .map(String.init)
            guard parts.count == fields, let start = time(parts[startAt]), let end = time(parts[endAt]), end > start else { continue }
            var body = parts[fields - 1]
            body = body.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            body = body.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
            let lines = body.split(separator: "\n").map { clean(String($0)) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            cues.append(SubtitleCue(start: start, end: end, text: lines.joined(separator: "\n")))
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "00:01:02,500", "01:02.500" or "1:02:03.5" → seconds.
    static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = t.split(separator: ":").map(String.init)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for (i, p) in parts.enumerated() {
            guard let v = Double(p), v >= 0 else { return nil }
            total = i == parts.count - 1 ? total * 60 + v : total * 60 + v.rounded(.down)
        }
        return total
    }

    private static func clean(_ line: String) -> String {
        var s = line
        s = s.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// Text of a subtitle file: UTF-8 (with or without BOM), UTF-16 with a BOM, otherwise Windows-1256 (older Arabic
/// files), whose upper half is mapped by the table below.
public enum SubtitleText {
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: bytes.dropFirst(3), as: UTF8.self)
        }
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let little = bytes[0] == 0xFF
            var units: [UInt16] = []
            var i = 2
            while i + 1 < bytes.count {
                let a = UInt16(bytes[i]), b = UInt16(bytes[i + 1])
                units.append(little ? (b << 8 | a) : (a << 8 | b))
                i += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        if let s = String(bytes: bytes, encoding: .utf8) { return s }
        var out = String.UnicodeScalarView()
        for b in bytes {
            let code: UInt32 = b < 0x80 ? UInt32(b) : UInt32(cp1256[Int(b) - 0x80])
            if let u = Unicode.Scalar(code) { out.append(u) }
        }
        return String(out)
    }

    /// Windows-1256, bytes 0x80...0xFF.
    static let cp1256: [UInt16] = [
        0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0679, 0x2039, 0x0152, 0x0686, 0x0698, 0x0688,
        0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x06A9, 0x2122, 0x0691, 0x203A, 0x0153, 0x200C, 0x200D, 0x06BA,
        0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6, 0x00A7, 0x00A8, 0x00A9, 0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF,
        0x00B0, 0x00B1, 0x00B2, 0x00B3, 0x00B4, 0x00B5, 0x00B6, 0x00B7, 0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F,
        0x06C1, 0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627, 0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F,
        0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7, 0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643,
        0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7, 0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF,
        0x064B, 0x064C, 0x064D, 0x064E, 0x00F4, 0x064F, 0x0650, 0x00F7, 0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2,
    ]
}

/// The lines of one subtitle file, looked up by the film's second. `offset` > 0 shows every line later, < 0 earlier.
public struct SubtitleTimeline: Sendable {
    public let cues: [SubtitleCue]
    private let maxLength: Double

    public init(_ cues: [SubtitleCue]) {
        self.cues = cues.sorted { $0.start < $1.start }
        maxLength = cues.map { $0.end - $0.start }.max() ?? 0
    }

    public func text(at time: Double, offset: Double = 0) -> String? {
        let t = time - offset
        // First cue starting after t (binary search), then walk back over the ones that may still be on screen.
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= t { lo = mid + 1 } else { hi = mid }
        }
        var lines: [SubtitleCue] = []
        var i = lo - 1
        while i >= 0, t - cues[i].start <= maxLength {
            if cues[i].end > t { lines.append(cues[i]) }
            i -= 1
        }
        guard !lines.isEmpty else { return nil }
        return lines.reversed().map(\.text).joined(separator: "\n")
    }
}

/// His subtitle look and language (saved), and the timing for the film on screen (not saved: every file differs).
public struct SubtitleSettings: Codable, Hashable, Sendable {
    public enum Size: String, Codable, CaseIterable, Sendable {
        case small, medium, large
        /// Text size in landscape points.
        public var points: Double {
            switch self {
            case .small: return 16
            case .medium: return 20
            case .large: return 26
            }
        }
    }

    /// White text only (black and white rule): with a black edge, on a dark box, or with a soft shadow.
    public enum Style: String, Codable, CaseIterable, Sendable {
        case outline, box, shadow
    }

    /// QBB2-18 (TryBox's subtitle look): the text colour - white by default, or the three classic subtitle tints.
    public enum TextColor: String, Codable, CaseIterable, Sendable {
        case white, yellow, cyan, green
        /// sRGB 0...1.
        public var rgb: (r: Double, g: Double, b: Double) {
            switch self {
            case .white: return (1, 1, 1)
            case .yellow: return (1, 0.85, 0.2)
            case .cyan: return (0.45, 0.88, 1)
            case .green: return (0.5, 0.95, 0.6)
            }
        }
    }

    public var size: Size = .medium
    public var style: Style = .outline
    public var color: TextColor = .white
    /// QBB2-18: how far the line sits above its usual place, 0 (bottom) ... 1 (about a third up the screen).
    public var lift: Double = 0 { didSet { lift = Self.clamp(lift) } }
    /// QBB2-18: the darkness of the box behind the text (the "خلفية" style), 0.2 ... 1.
    public var boxOpacity: Double = 0.72 { didSet { boxOpacity = min(1, max(0.2, boxOpacity)) } }

    static func clamp(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
    /// ISO 639-1 code of the language picked by default ("ar"), or "off".
    public var language: String = "ar"
    /// His own change, seconds: > 0 later, < 0 earlier. Quarter-second steps, at most 3 s either way (QBB2-10: the
    /// automatic sync does the big part; this is the fine touch on top of it).
    public private(set) var offset: Double = 0
    /// Found by the automatic sync for the file on screen (not saved with his look; kept per title by the player).
    public var autoOffset: Double = 0
    /// What the player applies: the automatic sync plus his own change.
    public var total: Double { autoOffset + offset }

    public static let step = 0.25
    public static let limit = 3.0
    /// QBB2-22: the player's أبكر / أخّر buttons move half a second per press (quarter steps still read back).
    public static let quickStep = 0.5

    /// QBB2-22: his own text size on top of the size choice (0.7 ... 1.6, steps of 0.1; 1 = as the size says).
    public var textScale: Double = 1 { didSet { textScale = Self.clampScale(textScale) } }
    /// The text size drawn, in landscape points.
    public var points: Double { size.points * textScale }
    public static let scaleRange: ClosedRange<Double> = 0.7...1.6
    static func clampScale(_ v: Double) -> Double {
        guard v.isFinite else { return 1 }
        return (min(scaleRange.upperBound, max(scaleRange.lowerBound, v)) * 10).rounded() / 10
    }
    public mutating func biggerText() { textScale = Self.clampScale(textScale + 0.1) }
    public mutating func smallerText() { textScale = Self.clampScale(textScale - 0.1) }

    public init() {}

    public mutating func later() { offset = min(Self.limit, ((offset + Self.step) * 4).rounded() / 4) }
    public mutating func earlier() { offset = max(-Self.limit, ((offset - Self.step) * 4).rounded() / 4) }
    /// QBB2-22: half a second later / earlier (the player's buttons).
    public mutating func nudge(_ delta: Double) { setOffset(offset + delta) }
    public mutating func resetOffset() { offset = 0 }
    public mutating func setOffset(_ v: Double) { offset = max(-Self.limit, min(Self.limit, (v * 4).rounded() / 4)) }

    /// "+0.5", "-1.0", "0.0" (Western digits, one decimal).
    public var offsetLabel: String {
        let v = (offset * 100).rounded() / 100
        let body = String(format: "%.2f", abs(v))
        if v > 0 { return "+" + body }
        if v < 0 { return "-" + body }
        return body
    }

    private enum CodingKeys: String, CodingKey { case size, style, language, color, lift, boxOpacity, textScale }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = (try? c.decode(Size.self, forKey: .size)) ?? .medium
        style = (try? c.decode(Style.self, forKey: .style)) ?? .outline
        language = (try? c.decode(String.self, forKey: .language)) ?? "ar"
        color = (try? c.decode(TextColor.self, forKey: .color)) ?? .white
        lift = Self.clamp((try? c.decode(Double.self, forKey: .lift)) ?? 0)
        boxOpacity = min(1, max(0.2, (try? c.decode(Double.self, forKey: .boxOpacity)) ?? 0.72))
        textScale = Self.clampScale((try? c.decode(Double.self, forKey: .textScale)) ?? 1)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(size, forKey: .size)
        try c.encode(style, forKey: .style)
        try c.encode(language, forKey: .language)
        try c.encode(color, forKey: .color)
        try c.encode(lift, forKey: .lift)
        try c.encode(boxOpacity, forKey: .boxOpacity)
        try c.encode(textScale, forKey: .textScale)
    }
}

/// Which subtitle to turn on by itself: the first in his language, unless the film is already in that language
/// (or he chose none).
public enum SubtitleAutoPick {
    public static func index(languages: [String?], preferred: String, original: String?) -> Int? {
        guard preferred != "off", !preferred.isEmpty else { return nil }
        if let original, original.lowercased() == preferred.lowercased() { return nil }
        return languages.firstIndex { $0?.lowercased() == preferred.lowercased() }
    }
}

/// When VLC stops near the end of the file, the film simply ended (it is not a broken link).
public enum PlaybackEnd {
    public static func isNaturalEnd(time: Double, duration: Double) -> Bool {
        guard duration > 0, time > 0 else { return false }
        return time >= duration - 3 || time >= duration * 0.97
    }
}

/// The player's loading ring follows the film's own clock, never VLC's "buffering" state (VLC keeps reporting it on
/// network files while the picture plays fine). Stalled = he wants it playing and the time has not moved for
/// `after` seconds; it clears at the first reading where the time moved (forward or back after a seek).
public struct StallDetector: Sendable {
    public private(set) var stalled = false
    public let after: TimeInterval
    private var lastTime: Double?
    private var lastMove: Date?

    public init(after: TimeInterval = 1.0) { self.after = after }

    @discardableResult
    public mutating func feed(wantPlaying: Bool, time: Double, at now: Date = Date()) -> Bool {
        guard wantPlaying else {
            reset()
            return false
        }
        if let last = lastTime, abs(time - last) < 0.01, let moved = lastMove {
            if now.timeIntervalSince(moved) >= after { stalled = true }
        } else {
            lastTime = time
            lastMove = now
            stalled = false
        }
        return stalled
    }

    public mutating func reset() {
        stalled = false
        lastTime = nil
        lastMove = nil
    }
}
