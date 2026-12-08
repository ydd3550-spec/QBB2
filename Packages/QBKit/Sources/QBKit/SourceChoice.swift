import Foundation

// QBB2-32: how the player chooses the source to start with (Settings › التشغيل › «اختيار المصدر"), and the next
// episode on the same source. Ideas from Nuvio's auto-play (its MANUAL / REGEX modes and its binge-group pick),
// written fresh and kept simple: plain words instead of a regex, and the app's own automatic pick stays the default.

/// Settings › التشغيل › «اختيار المصدر».
public enum SourceChoiceMode: String, CaseIterable, Sendable {
    /// تلقائي: the app's own pick (rank order + measured pick + race), as before. The default.
    case automatic
    /// أختار بنفسي: the sources list opens and nothing plays until he taps one.
    case manual
    /// فضّل كلمة: the first ready source whose text has his words wins; none in time → automatic.
    case keyword

    public static let standard: SourceChoiceMode = .automatic

    /// The saved value, or the default for anything unknown / missing.
    public static func saved(_ raw: String?) -> SourceChoiceMode {
        raw.flatMap { SourceChoiceMode(rawValue: $0) } ?? standard
    }
}

/// What a preference says the player should do now.
public enum SourceChoiceDecision: Equatable, Sendable {
    /// Open this candidate (index in the try order).
    case pick(Int)
    /// Nothing fits yet, but more answers may still bring one: ask again shortly.
    case wait
    /// Nothing fits in time: the usual automatic pick.
    case automatic
}

/// His words for «فضّل كلمة»: every plain word must be there (any case); a word after «بدون» or with a leading
/// "-" must not be ("4K", "Torrentio", "1080p -CAM", "4K بدون HDCAM"). Words match whole (CAM does not hit HDCAM).
public struct SourceWordRule: Equatable, Sendable {
    public let include: [String]
    public let exclude: [String]

    public init(_ text: String) {
        var inc: [String] = [], exc: [String] = []
        var negateNext = false
        let words = text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "،" || $0 == "\n" || $0 == "\t" }).map(String.init)
        for raw in words {
            let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»"))
            if w.isEmpty { continue }
            if w == "بدون" || w.lowercased() == "without" {
                negateNext = true
                continue
            }
            if let first = w.first, first == "-" || first == "–" || first == "−" {
                let rest = String(w.dropFirst())
                if !rest.isEmpty { exc.append(rest) }
                negateNext = false
                continue
            }
            if negateNext { exc.append(w) } else { inc.append(w) }
            negateNext = false
        }
        include = inc
        exclude = exc
    }

    public var isEmpty: Bool { include.isEmpty && exclude.isEmpty }

    /// The text of a source the rule is read against: add-on name, name, title, description and file name.
    public static func text(_ s: AddonStream) -> String {
        [s.addonName, s.name, s.title, s.addonDescription ?? "", s.fileName ?? ""].joined(separator: " ")
    }

    public func matches(_ s: AddonStream) -> Bool { matches(text: Self.text(s)) }

    public func matches(text: String) -> Bool {
        guard !isEmpty else { return false }
        for w in include where !Self.contains(text, word: w) { return false }
        for w in exclude where Self.contains(text, word: w) { return false }
        return true
    }

    /// The word as a whole word (letters and digits around it end it), any case; his text is escaped, never a pattern.
    static func contains(_ text: String, word: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let pattern = "(?<![\\p{L}\\p{N}])" + escaped + "(?![\\p{L}\\p{N}])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text.range(of: word, options: [.caseInsensitive]) != nil
        }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

public enum SourceChoice {
    /// How long a preference (his word, or the same source as the last episode) waits for the add-ons, from the first
    /// link found, before the automatic pick takes over (Nuvio waits 3 s by default).
    public static let preferenceWait: Double = 3.0

    /// «فضّل كلمة»: the first ready candidate (try order) his words match.
    /// - eligible: not tried yet and not known dead.
    /// - matches: how a source is checked against the rule (the player passes a cached check; default: the rule).
    public static func keyword(_ candidates: [AddonStream], eligible: [Bool], rule: SourceWordRule,
                               allAnswered: Bool, waited: Double,
                               matches: ((AddonStream) -> Bool)? = nil) -> SourceChoiceDecision {
        guard !rule.isEmpty else { return .automatic }
        let check = matches ?? { rule.matches($0) }
        for (i, c) in candidates.enumerated() where i < eligible.count && eligible[i] && check(c) {
            return .pick(i)
        }
        return settle(allAnswered: allAnswered, waited: waited)
    }

    /// The next episode: first the same add-on's file named like the last one with the season / episode moved on,
    /// then the same add-on's same bingeGroup; else nothing (the usual pick). Waits (bounded) for that add-on.
    public static func binge(_ candidates: [AddonStream], eligible: [Bool], last: LastSource,
                             season: Int, episode: Int, addonAnswered: Bool, allAnswered: Bool, waited: Double) -> SourceChoiceDecision {
        if let i = bingeIndex(candidates, eligible: eligible, last: last, season: season, episode: episode) { return .pick(i) }
        if addonAnswered { return .automatic }
        return settle(allAnswered: allAnswered, waited: waited)
    }

    static func settle(allAnswered: Bool, waited: Double) -> SourceChoiceDecision {
        if allAnswered || waited >= preferenceWait { return .automatic }
        return .wait
    }

    /// The candidate for the next episode, in the order above; nil when none.
    public static func bingeIndex(_ candidates: [AddonStream], eligible: [Bool], last: LastSource,
                                  season: Int, episode: Int) -> Int? {
        let ok: (Int) -> Bool = { $0 < eligible.count && eligible[$0] && candidates[$0].addonID == last.addonID }
        if let prev = last.fileName,
           let expected = EpisodeFilename.advance(prev, from: (last.season, last.episode), to: (season, episode)) {
            for (i, c) in candidates.enumerated() where ok(i) {
                if let name = c.releaseName, name.caseInsensitiveCompare(expected) == .orderedSame { return i }
            }
        }
        if let group = last.bingeGroup, !group.isEmpty {
            for (i, c) in candidates.enumerated() where ok(i) && c.bingeGroup == group { return i }
        }
        return nil
    }
}

/// QBB2-32: what played last for a show (kept in memory only, per profile): enough to find the same release next.
public struct LastSource: Equatable, Sendable {
    public let addonID: String
    public let fileName: String?
    public let bingeGroup: String?
    public let season: Int
    public let episode: Int

    public init(addonID: String, fileName: String?, bingeGroup: String?, season: Int, episode: Int) {
        self.addonID = addonID; self.fileName = fileName; self.bingeGroup = bingeGroup
        self.season = season; self.episode = episode
    }

    public init(_ s: AddonStream, season: Int, episode: Int) {
        self.init(addonID: s.addonID, fileName: s.releaseName, bingeGroup: s.bingeGroup, season: season, episode: episode)
    }

    /// The episode asked for comes right after this one (same season +1, or the next season's first).
    public func isFollowed(by season: Int, _ episode: Int) -> Bool {
        (season == self.season && episode == self.episode + 1) || (season == self.season + 1 && episode == 1)
    }
}

public extension AddonStream {
    /// The release's file name: the add-on's filename hint, else the link's last part when it looks like a file.
    var releaseName: String? {
        if let f = fileName?.trimmingCharacters(in: .whitespaces), !f.isEmpty { return f }
        let last = url.lastPathComponent
        guard last.contains("."), last.count > 4, !LinkCheck.isMagnet(url) else { return nil }
        return last.removingPercentEncoding ?? last
    }
}

/// QBB2-32: a file name with its season / episode moved on ("Show.S01E02.1080p.mkv" → "Show.S01E03.1080p.mkv").
/// Patterns: S01E02 (any separator), 1x02 (a resolution such as 1920x1080 never matches), and E02 alone (same
/// season only). The digits keep their zero-padding width.
public enum EpisodeFilename {
    public static func advance(_ name: String, from: (season: Int, episode: Int), to: (season: Int, episode: Int)) -> String? {
        // S01E02 / s1.e2 / S01 E02
        if let r = replace(name, pattern: "(?<![A-Za-z0-9])([Ss])(\\d{1,3})([ ._-]?[Ee])(\\d{1,4})(?!\\d)",
                           seasonGroup: 2, episodeGroup: 4, from: from, to: to) { return r }
        // 1x02 (season of at most two digits with no digit before it; 1920x1080 cannot match)
        if let r = replace(name, pattern: "(?<![0-9A-Za-z])(\\d{1,2})([xX])(\\d{2,3})(?![0-9])",
                           seasonGroup: 1, episodeGroup: 3, from: from, to: to) { return r }
        // E02 / EP02 / Episode 02: no season in the name, so only inside one season.
        if from.season == to.season,
           let r = replace(name, pattern: "(?<![A-Za-z0-9])([Ee](?:[Pp]|pisode)?[ ._-]?)(\\d{1,4})(?!\\d)",
                           seasonGroup: nil, episodeGroup: 2, from: from, to: to) { return r }
        return nil
    }

    private static func replace(_ name: String, pattern: String, seasonGroup: Int?, episodeGroup: Int,
                                from: (season: Int, episode: Int), to: (season: Int, episode: Int)) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = name as NSString
        for m in re.matches(in: name, range: NSRange(location: 0, length: ns.length)) {
            let epRange = m.range(at: episodeGroup)
            let epText = ns.substring(with: epRange)
            guard Int(epText) == from.episode else { continue }
            var out = name
            var pieces: [(NSRange, String)] = [(epRange, padded(to.episode, width: epText.count))]
            if let sg = seasonGroup {
                let sRange = m.range(at: sg)
                let sText = ns.substring(with: sRange)
                guard Int(sText) == from.season else { continue }
                pieces.append((sRange, padded(to.season, width: sText.count)))
            }
            // Replace from the end so earlier ranges stay right.
            for (range, text) in pieces.sorted(by: { $0.0.location > $1.0.location }) {
                guard let r = Range(range, in: out) else { return nil }
                out.replaceSubrange(r, with: text)
            }
            return out
        }
        return nil
    }

    static func padded(_ n: Int, width: Int) -> String {
        let digits = String(n)
        return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
    }
}
