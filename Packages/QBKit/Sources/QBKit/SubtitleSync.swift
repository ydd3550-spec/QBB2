import Foundation

// QBB2-10: exact subtitle timing.
//
// Old QB matched subtitles to the film by sound energy (loud = talk), which failed on music, noise and quiet talk.
// Here the phone's own speech recognition (on the phone, no internet) listens to a few seconds of the film and gives
// the words with their times. Then:
//  1. Words matched to a subtitle file in the same language give the offset directly (exact, from a few words).
//  2. A subtitle in another language (Arabic subtitles for an English film) is lined up with that same-language file
//     by the rhythm of their lines (both files follow the same dialogue), so it gets its exact offset too.
//  3. Without a same-language file, the moments speech starts are lined up with the starts of the subtitle lines.
// All pure logic here; the app does the listening.

/// One word heard in the film: its text and the film second it starts at.
public struct HeardWord: Hashable, Sendable {
    public let text: String
    public let time: Double
    public init(text: String, time: Double) { self.text = text; self.time = time }
}

public enum SubtitleSync {
    /// Lowercased letters/digits words, short filler words dropped.
    static func words(_ s: String) -> [String] {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { String($0).replacingOccurrences(of: "'", with: "") }
            .filter { !$0.isEmpty }
    }

    static let filler: Set<String> = ["the", "a", "an", "and", "to", "of", "i", "you", "it", "is", "in", "on", "oh", "uh",
                                      "um", "yeah", "yes", "no", "ok", "okay", "hey", "what", "that", "this", "me", "we"]

    /// Offset (seconds; > 0 = show the file later) from words heard vs a subtitle file in the same language.
    /// Uses runs of 2+ consecutive meaningful words found in one line (a single common word proves nothing). Nil
    /// when fewer than 2 matches agree within 0.6 s.
    public static func offset(heard: [HeardWord], cues: [SubtitleCue], window: Double = 60) -> Double? {
        guard heard.count >= 2, !cues.isEmpty else { return nil }
        let start = heard.map(\.time).min() ?? 0
        // Lines around where we listened (the file can be off by up to `window` seconds).
        let near = cues.filter { $0.start > start - window - 30 && $0.start < start + window + 60 }
        let lineWords = near.map { (cue: $0, words: words($0.text)) }
        var estimates: [Double] = []
        var i = 0
        while i + 1 < heard.count {
            let a = words(heard[i].text).first ?? "", b = words(heard[i + 1].text).first ?? ""
            defer { i += 1 }
            guard !a.isEmpty, !b.isEmpty, !(filler.contains(a) && filler.contains(b)) else { continue }
            var hits: [Double] = []
            for l in lineWords {
                guard let k = indexOfPair(a, b, in: l.words) else { continue }
                // Spread the line's time over its words to place word k.
                let n = max(1, l.words.count)
                let at = l.cue.start + (l.cue.end - l.cue.start) * Double(k) / Double(n)
                hits.append(heard[i].time - at)
            }
            // A pair found in several lines far apart is ambiguous.
            if hits.count == 1 { estimates.append(hits[0]) }
            else if hits.count > 1, let lo = hits.min(), let hi = hits.max(), hi - lo < 1 { estimates.append(hits[0]) }
        }
        return consensus(estimates, tolerance: 0.6, needed: 2)
    }

    static func indexOfPair(_ a: String, _ b: String, in w: [String]) -> Int? {
        guard w.count >= 2 else { return nil }
        for k in 0..<(w.count - 1) where w[k] == a && w[k + 1] == b { return k }
        return nil
    }

    /// The value most estimates agree on (within `tolerance`), averaged; nil when fewer than `needed` agree.
    static func consensus(_ values: [Double], tolerance: Double, needed: Int) -> Double? {
        guard values.count >= needed else { return nil }
        var best: [Double] = []
        for v in values {
            let group = values.filter { abs($0 - v) <= tolerance }
            if group.count > best.count { best = group }
        }
        guard best.count >= needed else { return nil }
        let sorted = best.sorted()
        return sorted[sorted.count / 2]
    }

    /// Offset that lines up the start times `a` with the start times `b` (seconds to add to `b` to match `a`), by
    /// the rhythm of their lines: every shift from -range to +range in 0.05 s steps is scored by how many starts
    /// meet within 0.3 s. Nil when no shift is clearly better than the rest.
    public static func align(_ a: [Double], to b: [Double], range: Double = 30, step: Double = 0.05) -> Double? {
        alignScored(a, to: b, range: range, step: step)?.offset
    }

    /// The same, with how well it fits (0...1: share of starts that met). Used to pick, among several files in one
    /// language, the one that really belongs to the playing film (item 31).
    public static func alignScored(_ a: [Double], to b: [Double], range: Double = 30, step: Double = 0.05) -> (offset: Double, score: Double)? {
        guard a.count >= 4, b.count >= 4 else { return nil }
        let sa = a.sorted(), sb = b.sorted()
        func score(_ shift: Double) -> Int {
            var n = 0, j = 0
            for t in sb {
                let x = t + shift
                while j < sa.count && sa[j] < x - 0.3 { j += 1 }
                if j < sa.count && abs(sa[j] - x) <= 0.3 { n += 1 }
            }
            return n
        }
        var bestShift = 0.0, bestScore = -1, second = -1
        var shift = -range
        var scores: [(Double, Int)] = []
        while shift <= range + 1e-9 {
            let s = score(shift)
            scores.append((shift, s))
            if s > bestScore { bestScore = s; bestShift = shift }
            shift += step
        }
        // The runner-up away from the winner (shifts next to the winner score almost the same).
        for (sh, s) in scores where abs(sh - bestShift) > 1.0 { second = max(second, s) }
        let needed = max(3, Int(Double(min(sa.count, sb.count)) * 0.25))
        guard bestScore >= needed, Double(bestScore) >= Double(max(second, 1)) * 1.5 else { return nil }
        let fit = Double(bestScore) / Double(max(1, min(sa.count, sb.count)))
        // Refine: the mean of the matched differences at the best shift.
        var diffs: [Double] = []
        for t in sb {
            let x = t + bestShift
            if let m = nearest(sa, to: x), abs(m - x) <= 0.3 { diffs.append(m - t) }
        }
        guard !diffs.isEmpty else { return (bestShift, fit) }
        return ((diffs.reduce(0, +) / Double(diffs.count) * 100).rounded() / 100, fit)
    }

    /// The value of the ascending list `sorted` closest to `x`, the lower one on a tie: the same answer as
    /// `sorted.min { abs($0 - x) < abs($1 - x) }`, found by halving (QBB2-14: was a full scan per line, about two
    /// million steps for a long file, run for every file compared during a sync).
    static func nearest(_ sorted: [Double], to x: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sorted[mid] < x { lo = mid + 1 } else { hi = mid }
        }
        // lo = first index with a value >= x. The closest is there or just before it.
        if lo == 0 { return sorted[0] }
        if lo == sorted.count { return sorted[sorted.count - 1] }
        let below = sorted[lo - 1], above = sorted[lo]
        return abs(below - x) <= abs(above - x) ? below : above
    }

    /// Offset and fit of a file against the moments speech started (no same-language file).
    public static func fit(speechStarts: [Double], cues: [SubtitleCue], range: Double = 20) -> (offset: Double, score: Double)? {
        guard speechStarts.count >= 4 else { return nil }
        let lo = (speechStarts.min() ?? 0) - range - 5, hi = (speechStarts.max() ?? 0) + range + 5
        let starts = cues.map(\.start).filter { $0 >= lo && $0 <= hi }
        guard let r = alignScored(starts, to: speechStarts, range: range) else { return nil }
        return (((-r.offset) * 100).rounded() / 100, r.score)
    }

    /// Offset and fit of a file against a reference file whose own offset is known.
    public static func fit(other: [SubtitleCue], reference: [SubtitleCue], referenceOffset: Double) -> (offset: Double, score: Double)? {
        guard let r = alignScored(reference.map(\.start), to: other.map(\.start)) else { return nil }
        return (((r.offset + referenceOffset) * 100).rounded() / 100, r.score)
    }

    /// Offset for a subtitle file in another language: lined up with a same-language file whose own offset is known.
    public static func offset(other: [SubtitleCue], reference: [SubtitleCue], referenceOffset: Double) -> Double? {
        guard let d = align(reference.map(\.start), to: other.map(\.start)) else { return nil }
        return ((d + referenceOffset) * 100).rounded() / 100
    }

    /// Offset from the moments speech starts (after 0.5 s of quiet) vs line starts, when no same-language file is
    /// there. Needs at least 4 speech starts.
    public static func offset(speechStarts: [Double], cues: [SubtitleCue], range: Double = 20) -> Double? {
        guard speechStarts.count >= 4 else { return nil }
        let lo = (speechStarts.min() ?? 0) - range - 5, hi = (speechStarts.max() ?? 0) + range + 5
        let starts = cues.map(\.start).filter { $0 >= lo && $0 <= hi }
        guard let d = align(starts, to: speechStarts, range: range) else { return nil }
        // align gives the shift that moves speech onto lines; the lines must move the other way.
        return ((-d) * 100).rounded() / 100
    }

    /// Speech starts from heard words: a word that comes after at least `gap` seconds of quiet.
    public static func speechStarts(_ heard: [HeardWord], gap: Double = 0.5) -> [Double] {
        var out: [Double] = []
        var last: Double?
        for w in heard.sorted(by: { $0.time < $1.time }) {
            if last == nil || w.time - last! >= gap { out.append(w.time) }
            last = w.time
        }
        return out
    }
}

// MARK: - Subtitle folders (the list in the player)

/// The subtitles list: one folder per language (Arabic first, then his other subtitle language, then the rest by
/// how many files they have), opened to see its files.
public struct SubtitleFolder: Hashable, Sendable, Identifiable {
    public var id: String { code }
    /// ISO 639-1, or "und" when the file does not say.
    public let code: String
    /// Indexes into the flat list given to `group`.
    public let items: [Int]
}

public enum SubtitleFolders {
    public static func group(languages: [String?], preferred: String = "ar") -> [SubtitleFolder] {
        var order: [String] = []
        var map: [String: [Int]] = [:]
        for (i, l) in languages.enumerated() {
            let c = (l.flatMap { $0.isEmpty ? nil : $0 } ?? "und").lowercased()
            if map[c] == nil { order.append(c) }
            map[c, default: []].append(i)
        }
        let firsts = ["ar", preferred.lowercased(), "en"]
        order.sort { a, b in
            let ia = firsts.firstIndex(of: a) ?? 9, ib = firsts.firstIndex(of: b) ?? 9
            if ia != ib { return ia < ib }
            if a == "und" || b == "und" { return b == "und" }
            let ca = map[a]?.count ?? 0, cb = map[b]?.count ?? 0
            return ca != cb ? ca > cb : a < b
        }
        return order.map { SubtitleFolder(code: $0, items: map[$0]!) }
    }
}

// MARK: - Per-series choices

/// What he chose for one film or series, kept across its episodes: the subtitle language (or none), his own timing
/// change, and the sound language. Size and style are his for every title (Settings).
public struct TitleChoice: Codable, Hashable, Sendable {
    /// "ar", "en"... or "off"; nil = not chosen for this title (the default language from Settings applies).
    public var subtitleLanguage: String?
    /// His own timing change on top of the automatic sync (seconds, > 0 later).
    public var manualOffset: Double = 0
    /// The sound language he picked (ISO 639-1), nil = automatic (original language).
    public var audioLanguage: String?

    public init(subtitleLanguage: String? = nil, manualOffset: Double = 0, audioLanguage: String? = nil) {
        self.subtitleLanguage = subtitleLanguage; self.manualOffset = manualOffset; self.audioLanguage = audioLanguage
    }
}

/// All titles' choices, by the film's or series' TMDB id (so every episode of a series shares one).
public struct TitleChoices: Codable, Hashable, Sendable {
    public private(set) var byTitle: [String: TitleChoice] = [:]

    public init() {}

    public static func key(_ kind: MediaKind, _ tmdbID: Int) -> String { "\(kind.rawValue)-\(tmdbID)" }

    public func choice(_ kind: MediaKind, _ tmdbID: Int) -> TitleChoice? { byTitle[Self.key(kind, tmdbID)] }

    public mutating func update(_ kind: MediaKind, _ tmdbID: Int, _ change: (inout TitleChoice) -> Void) {
        var c = byTitle[Self.key(kind, tmdbID)] ?? TitleChoice()
        change(&c)
        byTitle[Self.key(kind, tmdbID)] = c
    }

    /// The subtitle language to turn on for this title: his choice for it, else the default from Settings unless
    /// the title is already in that language. nil = none.
    public func subtitleLanguage(_ kind: MediaKind, _ tmdbID: Int, defaultLanguage: String, original: String?) -> String? {
        if let c = choice(kind, tmdbID)?.subtitleLanguage { return c == "off" ? nil : c }
        guard defaultLanguage != "off", !defaultLanguage.isEmpty else { return nil }
        if let original, original.lowercased() == defaultLanguage.lowercased() { return nil }
        return defaultLanguage
    }
}

// MARK: - Finished, replay

/// A position counts as the end once only the credits are left: 92% or more, or within the last few minutes
/// (at most 3 min, at least 45 s). Resuming there used to open the film at its credits, where it ended at once, so
/// a finished episode could not be watched again (QBB2-10 item 24): a finished one starts from the beginning.
public enum ResumePolicy {
    public static let minimum: Double = 10

    public static func finished(position: Double, duration: Double) -> Bool {
        guard duration > 0, position.isFinite else { return false }
        if position >= duration * 0.92 { return true }
        return duration - position <= min(180, max(45, duration * 0.04))
    }

    /// Where to start: the saved second, or nil (from the beginning) when it is too early or finished.
    public static func start(position: Double, duration: Double) -> Double? {
        guard position.isFinite, position >= minimum else { return nil }
        if finished(position: position, duration: duration) { return nil }
        return position
    }
}

// MARK: - The file's fingerprint for subtitle matching (item 31)

/// OpenSubtitles' file hash: the file size plus the first and the last 64 KB read as little-endian 64-bit numbers,
/// added with overflow, as 16 hex digits. Subtitle add-ons that know it (OpenSubtitles v3 takes videoHash and
/// videoSize) answer with the subtitles made for exactly this file first.
public enum FileHash {
    public static let block = 65_536

    public static func openSubtitles(size: Int64, head: Data, tail: Data) -> String? {
        guard size >= Int64(block), head.count >= block, tail.count >= block else { return nil }
        var h = UInt64(bitPattern: size)
        for d in [head.prefix(block), tail.suffix(block)] {
            let bytes = [UInt8](d)
            var i = 0
            while i + 8 <= bytes.count {
                var v: UInt64 = 0
                for k in 0..<8 { v |= UInt64(bytes[i + k]) << (8 * UInt64(k)) }
                h = h &+ v
                i += 8
            }
        }
        return String(format: "%016llx", h)
    }
}

/// QBB2-16: the subtitle list's first level: Arabic, English and Turkish each as their own folder (every provider's
/// files of that language together, each file its own row), then "لغات أخرى" holding one folder per other
/// language (the most files first, unknown last). Folders with no files are not shown.
public enum SubtitleMenu {
    public static let pinned = ["ar", "en", "tr"]

    public static func top(_ folders: [SubtitleFolder]) -> (pinned: [SubtitleFolder], others: [SubtitleFolder]) {
        let pins = pinned.compactMap { code in folders.first { $0.code == code && !$0.items.isEmpty } }
        let rest = folders.filter { !pinned.contains($0.code) && !$0.items.isEmpty }.sorted { a, b in
            if (a.code == "und") != (b.code == "und") { return b.code == "und" }
            return a.items.count != b.items.count ? a.items.count > b.items.count : a.code < b.code
        }
        return (pins, rest)
    }

    /// Files in all the other languages together (the "لغات أخرى (N)" count).
    public static func othersCount(_ others: [SubtitleFolder]) -> Int { others.reduce(0) { $0 + $1.items.count } }
}
