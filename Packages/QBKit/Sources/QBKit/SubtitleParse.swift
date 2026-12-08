import Foundation

// QBB2-22: subtitle files are read without ever dropping a line quietly. Every good cue is kept; a broken one is
// repaired when it can be (a missing or backwards end time gets a sensible one, text cut off by a stray blank line
// joins its cue, a line in another encoding is read in that encoding) and skipped only when nothing usable is left -
// and either way it is written down with its line number and why. SRT, WebVTT and ASS/SSA.

/// One thing that was wrong in a subtitle file.
public struct SubtitleIssue: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        /// The start (or the whole timing line) could not be read.
        case badTimestamp
        /// No end time on the timing line.
        case missingEnd
        /// The end is not after the start.
        case endBeforeStart
        /// Shown at the same time as the line before it (kept: two people can talk at once).
        case overlapping
        /// The exact same line twice (the second copy is left out).
        case duplicate
        /// Bytes that are not valid in the file's encoding.
        case badEncoding
        /// Text with a number but no timing line.
        case missingTiming
        /// A timing line with no text under it.
        case emptyText
        /// Text after a blank line inside a cue (joined to the cue before it).
        case orphanText
        /// An ASS/SSA Dialogue line with too few fields.
        case badFormat
    }

    /// What became of the line: left out, mended and shown, or shown as it was.
    public enum Outcome: String, Equatable, Sendable { case skipped, repaired, kept }

    /// 1-based line in the file.
    public let line: Int
    public let reason: Reason
    public let outcome: Outcome
    public let detail: String

    public init(line: Int, reason: Reason, outcome: Outcome, detail: String = "") {
        self.line = line; self.reason = reason; self.outcome = outcome; self.detail = detail
    }
}

/// The cues of a file and everything that was wrong in it.
public struct SubtitleReport: Equatable, Sendable {
    public enum Encoding: String, Equatable, Sendable { case utf8, utf8BOM, utf16LE, utf16BE, windows1256, mixed }

    public var cues: [SubtitleCue]
    /// At most `issueLimit` are kept; the counts below cover all of them.
    public var issues: [SubtitleIssue]
    public var encoding: Encoding
    public private(set) var skipped = 0
    public private(set) var repaired = 0
    public private(set) var kept = 0

    public static let issueLimit = 300

    public init(cues: [SubtitleCue] = [], issues: [SubtitleIssue] = [], encoding: Encoding = .utf8) {
        self.cues = cues
        self.issues = []
        self.encoding = encoding
        issues.forEach { add($0) }
    }

    mutating func add(_ i: SubtitleIssue) {
        switch i.outcome {
        case .skipped: skipped += 1
        case .repaired: repaired += 1
        case .kept: kept += 1
        }
        if issues.count < Self.issueLimit { issues.append(i) }
    }

    /// Lines he does not see (skipped) - the subtitle menu says how many.
    public var damagedLines: Int { skipped }
}

extension SubtitleParser {
    /// Bytes of a file → cues and a report (the encoding is found first; see SubtitleText.decodeReport).
    public static func read(_ data: Data) -> SubtitleReport {
        let decoded = SubtitleText.decodeReport(data)
        var out = SubtitleReport(cues: [], issues: decoded.issues, encoding: decoded.encoding)
        out.absorb(parseReport(decoded.text))
        return out
    }

    /// Text → cues and a report.
    public static func parseReport(_ raw: String) -> SubtitleReport {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lower = text.lowercased()
        if text.contains("Dialogue:"), lower.contains("[events]") { return assReport(text) }
        return srtReport(text)
    }

    // MARK: SRT / WebVTT

    private struct Raw {
        var timing: String
        var timingLine: Int
        var body: [(line: Int, text: String)] = []
    }

    private struct Built {
        var cue: SubtitleCue
        var line: Int
        /// The end was missing or backwards: set once the next cue's start is known.
        var needsEnd: Bool
    }

    static func srtReport(_ text: String) -> SubtitleReport {
        let lines = text.components(separatedBy: "\n")
        var report = SubtitleReport()
        var built: [Built] = []
        var current: Raw?
        var pending: [(line: Int, text: String)] = []
        var skipBlock = false

        func finish() {
            guard let raw = current else { return }
            current = nil
            let parts = raw.timing.components(separatedBy: "-->")
            guard parts.count == 2, let start = time(parts[0]) else {
                report.add(SubtitleIssue(line: raw.timingLine, reason: .badTimestamp, outcome: .skipped, detail: raw.timing))
                return
            }
            let body = raw.body.map { clean($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n")
            guard !body.isEmpty else {
                report.add(SubtitleIssue(line: raw.timingLine, reason: .emptyText, outcome: .skipped))
                return
            }
            let endToken = parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first ?? ""
            var needsEnd = false
            var end = start
            if endToken.isEmpty {
                report.add(SubtitleIssue(line: raw.timingLine, reason: .missingEnd, outcome: .repaired))
                needsEnd = true
            } else if let e = time(endToken) {
                if e > start { end = e } else {
                    report.add(SubtitleIssue(line: raw.timingLine, reason: .endBeforeStart, outcome: .repaired, detail: raw.timing))
                    needsEnd = true
                }
            } else {
                report.add(SubtitleIssue(line: raw.timingLine, reason: .missingEnd, outcome: .repaired, detail: endToken))
                needsEnd = true
            }
            built.append(Built(cue: SubtitleCue(start: start, end: end, text: body), line: raw.timingLine, needsEnd: needsEnd))
        }

        /// Lines that belong to no timing line: a cue number with no timing, or text cut off from its cue.
        func resolvePending(beforeTiming: Bool) {
            defer { pending = [] }
            var block = pending
            // Right before a timing line the last line is the cue's number / name.
            if beforeTiming, !block.isEmpty { block.removeLast() }
            guard let first = block.first else { return }
            if isIndex(first.text) {
                report.add(SubtitleIssue(line: first.line, reason: .missingTiming, outcome: .skipped,
                                         detail: block.dropFirst().map(\.text).joined(separator: " ")))
                return
            }
            let extra = block.map { clean($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n")
            guard !extra.isEmpty else { return }
            if var last = built.popLast() {
                last.cue = SubtitleCue(start: last.cue.start, end: last.cue.end, text: last.cue.text + "\n" + extra)
                built.append(last)
                report.add(SubtitleIssue(line: first.line, reason: .orphanText, outcome: .repaired))
            } else {
                report.add(SubtitleIssue(line: first.line, reason: .missingTiming, outcome: .skipped, detail: extra))
            }
        }

        for (i, line) in lines.enumerated() {
            let n = i + 1
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                finish()
                resolvePending(beforeTiming: false)
                skipBlock = false
                continue
            }
            if skipBlock { continue }
            if current == nil, pending.isEmpty, isHeader(t) {
                skipBlock = true
                continue
            }
            if t.contains("-->") {
                if var c = current {
                    // No blank line before this cue: its number ended up as the last text line of the one before.
                    if let last = c.body.last, isIndex(last.text) { c.body.removeLast() }
                    current = c
                    finish()
                }
                resolvePending(beforeTiming: true)
                current = Raw(timing: t, timingLine: n)
            } else if current != nil {
                current?.body.append((n, line))
            } else {
                pending.append((n, t))
            }
        }
        finish()
        resolvePending(beforeTiming: false)
        return finalize(built, into: report)
    }

    private static func isIndex(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.count <= 7 && t.allSatisfy(\.isNumber)
    }

    /// WebVTT's header and its NOTE / STYLE / REGION blocks (skipped up to the next blank line).
    private static func isHeader(_ t: String) -> Bool {
        t.hasPrefix("WEBVTT") || t == "NOTE" || t.hasPrefix("NOTE ") || t == "STYLE" || t == "REGION"
    }

    /// Sorted by time; missing ends filled (up to the next line's start, else by the text's length); exact copies
    /// left out; overlaps noted and kept.
    private static func finalize(_ input: [Built], into report: SubtitleReport) -> SubtitleReport {
        var r = report
        let sorted = input.enumerated().sorted { a, b in
            a.element.cue.start != b.element.cue.start ? a.element.cue.start < b.element.cue.start : a.offset < b.offset
        }.map(\.element)
        var out: [SubtitleCue] = []
        var lines: [Int] = []
        for (i, b) in sorted.enumerated() {
            var cue = b.cue
            if b.needsEnd {
                let guess = cue.start + min(7, max(1.5, 1 + 0.06 * Double(cue.text.count)))
                var end = guess
                if let next = sorted[(i + 1)...].first(where: { $0.cue.start > cue.start + 0.3 })?.cue.start { end = min(guess, next) }
                cue = SubtitleCue(start: cue.start, end: end, text: cue.text)
            }
            if let prev = out.last {
                if prev == cue {
                    r.add(SubtitleIssue(line: b.line, reason: .duplicate, outcome: .skipped))
                    continue
                }
                if cue.start < prev.end - 0.001 {
                    r.add(SubtitleIssue(line: b.line, reason: .overlapping, outcome: .kept,
                                        detail: "with line \(lines.last ?? 0)"))
                }
            }
            out.append(cue)
            lines.append(b.line)
        }
        r.cues = out
        return r
    }

    // MARK: ASS / SSA

    static func assReport(_ text: String) -> SubtitleReport {
        var report = SubtitleReport()
        var startAt = 1, endAt = 2, fields = 10
        var built: [Built] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let n = i + 1
            let l = raw.trimmingCharacters(in: .whitespaces)
            let low = l.lowercased()
            if low.hasPrefix("format:"), low.contains("text") {
                let names = l.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                fields = names.count
                startAt = names.firstIndex(of: "start") ?? 1
                endAt = names.firstIndex(of: "end") ?? 2
                continue
            }
            guard l.hasPrefix("Dialogue:") else { continue }
            let parts = l.dropFirst(9).split(separator: ",", maxSplits: max(1, fields - 1), omittingEmptySubsequences: false)
                .map(String.init)
            guard parts.count == fields, startAt < fields, endAt < fields else {
                report.add(SubtitleIssue(line: n, reason: .badFormat, outcome: .skipped, detail: "\(parts.count)/\(fields) fields"))
                continue
            }
            guard let start = time(parts[startAt]) else {
                report.add(SubtitleIssue(line: n, reason: .badTimestamp, outcome: .skipped, detail: parts[startAt]))
                continue
            }
            var body = parts[fields - 1]
            // Vector drawings ({\p1} ...) are pictures, not words.
            if body.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { continue }
            body = body.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            body = body.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
            let textLines = body.split(separator: "\n").map { clean(String($0)) }.filter { !$0.isEmpty }
            // An empty Dialogue line is common in ASS (effects, placeholders): nothing to show, nothing broken.
            guard !textLines.isEmpty else { continue }
            var needsEnd = false
            var end = start
            if let e = time(parts[endAt]) {
                if e > start { end = e } else {
                    report.add(SubtitleIssue(line: n, reason: .endBeforeStart, outcome: .repaired))
                    needsEnd = true
                }
            } else {
                report.add(SubtitleIssue(line: n, reason: .missingEnd, outcome: .repaired, detail: parts[endAt]))
                needsEnd = true
            }
            built.append(Built(cue: SubtitleCue(start: start, end: end, text: textLines.joined(separator: "\n")), line: n, needsEnd: needsEnd))
        }
        return finalize(built, into: report)
    }
}

extension SubtitleReport {
    /// Adds another report's cues-independent counts and issues (used when the decoding and the parsing each found
    /// things).
    mutating func absorb(_ other: SubtitleReport) {
        cues = other.cues
        for i in other.issues { add(i) }
        // Issues past the other report's cap still count.
        let extraSkipped = other.skipped - other.issues.filter { $0.outcome == .skipped }.count
        let extraRepaired = other.repaired - other.issues.filter { $0.outcome == .repaired }.count
        let extraKept = other.kept - other.issues.filter { $0.outcome == .kept }.count
        skipped += max(0, extraSkipped)
        repaired += max(0, extraRepaired)
        kept += max(0, extraKept)
    }
}

// MARK: - encodings

extension SubtitleText {
    public struct Decoded: Equatable, Sendable {
        public let text: String
        public let encoding: SubtitleReport.Encoding
        public let issues: [SubtitleIssue]
    }

    /// UTF-8 (with or without BOM), UTF-16 with a BOM (or plainly UTF-16 without one), Windows-1256. A file that is
    /// UTF-8 except for some lines (two files glued together) is read line by line: those lines in Windows-1256,
    /// each written down. Bytes that fit no encoding become U+FFFD and their lines are written down.
    public static func decodeReport(_ data: Data) -> Decoded {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            let text = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            return Decoded(text: text, encoding: .utf8BOM, issues: replacementLines(text, reason: "invalid UTF-8"))
        }
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let little = bytes[0] == 0xFF
            let text = utf16(Array(bytes.dropFirst(2)), little: little)
            return Decoded(text: text, encoding: little ? .utf16LE : .utf16BE, issues: replacementLines(text, reason: "invalid UTF-16"))
        }
        if let little = utf16WithoutBOM(bytes) {
            let text = utf16(bytes, little: little)
            return Decoded(text: text, encoding: little ? .utf16LE : .utf16BE, issues: replacementLines(text, reason: "invalid UTF-16"))
        }
        let scan = utf8Scan(bytes)
        if scan.invalid == 0 { return Decoded(text: String(decoding: bytes, as: UTF8.self), encoding: .utf8, issues: []) }
        if scan.valid > 0, scan.valid >= scan.invalid * 3 {
            // Mostly UTF-8: line by line.
            var out: [String] = []
            var issues: [SubtitleIssue] = []
            for (i, line) in bytes.split(separator: 0x0A, omittingEmptySubsequences: false).enumerated() {
                let lb = Array(line)
                if utf8Scan(lb).invalid == 0 {
                    out.append(String(decoding: lb, as: UTF8.self))
                } else {
                    out.append(windows1256(lb))
                    issues.append(SubtitleIssue(line: i + 1, reason: .badEncoding, outcome: .repaired, detail: "read as Windows-1256"))
                }
            }
            return Decoded(text: out.joined(separator: "\n"), encoding: .mixed, issues: issues)
        }
        return Decoded(text: windows1256(bytes), encoding: .windows1256, issues: [])
    }

    private static func utf16(_ b: [UInt8], little: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(b.count / 2)
        var i = 0
        while i + 1 < b.count {
            let a = UInt16(b[i]), c = UInt16(b[i + 1])
            units.append(little ? (c << 8 | a) : (a << 8 | c))
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Many zero bytes on one side of each pair: UTF-16 with no BOM (true = little endian).
    static func utf16WithoutBOM(_ b: [UInt8]) -> Bool? {
        let n = min(b.count, 4000) / 2 * 2
        guard n >= 8 else { return nil }
        var evenZero = 0, oddZero = 0
        for i in stride(from: 0, to: n, by: 2) {
            if b[i] == 0 { evenZero += 1 }
            if b[i + 1] == 0 { oddZero += 1 }
        }
        let pairs = n / 2
        if oddZero * 10 >= pairs * 3, evenZero * 10 < pairs { return true }
        if evenZero * 10 >= pairs * 3, oddZero * 10 < pairs { return false }
        return nil
    }

    /// Valid multi-byte sequences and invalid bytes in UTF-8.
    static func utf8Scan(_ b: [UInt8]) -> (valid: Int, invalid: Int) {
        var valid = 0, invalid = 0, i = 0
        while i < b.count {
            let c = b[i]
            if c < 0x80 { i += 1; continue }
            let len: Int
            if c >= 0xC2 && c <= 0xDF { len = 2 } else if c >= 0xE0 && c <= 0xEF { len = 3 } else if c >= 0xF0 && c <= 0xF4 { len = 4 } else { len = 0 }
            var ok = len > 0 && i + len <= b.count
            if ok { for k in 1..<len where b[i + k] & 0xC0 != 0x80 { ok = false } }
            if ok { valid += 1; i += len } else { invalid += 1; i += 1 }
        }
        return (valid, invalid)
    }

    static func windows1256(_ b: [UInt8]) -> String {
        var out = String.UnicodeScalarView()
        for x in b {
            let code: UInt32 = x < 0x80 ? UInt32(x) : UInt32(cp1256[Int(x) - 0x80])
            if let u = Unicode.Scalar(code) { out.append(u) }
        }
        return String(out)
    }

    private static func replacementLines(_ text: String, reason: String) -> [SubtitleIssue] {
        guard text.contains("\u{FFFD}") else { return [] }
        var out: [SubtitleIssue] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() where line.contains("\u{FFFD}") {
            out.append(SubtitleIssue(line: i + 1, reason: .badEncoding, outcome: .kept, detail: reason))
        }
        return out
    }
}
