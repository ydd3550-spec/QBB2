import Foundation

// QBB2-10: one clean list of sources for playing and for downloading. Grouped by picture quality (4K, 1080p, 720p,
// lower), the best one first and marked, one clean row per file (quality, size, language, add-on name; never the
// raw release title), duplicates and links already known to be dead left out.

/// Picture tier of a source.
public enum SourceTier: Int, Comparable, CaseIterable, Sendable {
    case uhd = 0, fhd, hd, low

    public static func < (a: SourceTier, b: SourceTier) -> Bool { a.rawValue < b.rawValue }

    public static func of(_ quality: Int?) -> SourceTier {
        switch quality ?? 0 {
        case 2000...: .uhd
        case 1000..<2000: .fhd
        case 700..<1000: .hd
        default: .low
        }
    }

    /// "4K", "1080p", "720p"; the lower group's name is given by the app (in his language).
    public var label: String? {
        switch self {
        case .uhd: "4K"
        case .fhd: "1080p"
        case .hd: "720p"
        case .low: nil
        }
    }
}

/// One row of the list.
public struct SourceRow: Hashable, Sendable, Identifiable {
    public var id: String { stream.id }
    public let stream: AddonStream
    public let tier: SourceTier
    /// "4K", "1080p", "720p", "480p", or nil when the add-on does not say.
    public let qualityLabel: String?
    /// File size in bytes, when the add-on says it.
    public let size: Int64?
    /// Audio languages read from the add-on's words (ISO 639-1), in a fixed order; empty when it says nothing.
    public let languages: [String]
    /// More than one sound track (MULTI / Dual).
    public let multiAudio: Bool
    /// The add-on it came from.
    public var addonName: String { stream.addonName }
    /// The best one to pick (marked in the list).
    public var best = false

    public var url: URL { stream.url }
}

public struct SourceGroup: Hashable, Sendable, Identifiable {
    public var id: Int { tier.rawValue }
    public let tier: SourceTier
    public var rows: [SourceRow]
}

public enum SourceList {
    /// Size the add-on wrote ("💾 2.3 GB", "Size: 700MB", "1.4 GiB"), in bytes.
    public static func size(of s: AddonStream) -> Int64? {
        if let v = s.videoSize, v > 0 { return v }
        let text = s.name + " " + s.title
        let pattern = #"(\d+(?:[.,]\d+)?)\s*(TB|TiB|GB|GiB|MB|MiB)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        var best: Int64?
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let num = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) ?? 0
            let unit = ns.substring(with: m.range(at: 2)).uppercased()
            let mult: Double
            switch unit {
            case "TB", "TIB": mult = 1_099_511_627_776
            case "GB", "GIB": mult = 1_073_741_824
            default: mult = 1_048_576
            }
            let v = Int64(num * mult)
            // The file's own size is the largest figure (some add-ons also write a per-episode or pack size).
            if v > 0 && v < 400 * 1_073_741_824 { best = max(best ?? 0, v) }
        }
        return best
    }

    public static func row(_ s: AddonStream) -> SourceRow {
        let reading = LanguageTags.read(s.label)
        let order = ["ar", "en", "ja", "ko", "fr", "es", "de", "it", "tr", "hi", "ru", "pt", "zh"]
        let langs = reading.languages.sorted { a, b in
            let ia = order.firstIndex(of: a) ?? 99, ib = order.firstIndex(of: b) ?? 99
            return ia != ib ? ia < ib : a < b
        }
        let q = s.quality
        return SourceRow(stream: s, tier: SourceTier.of(q), qualityLabel: q.map { SourceBatches.qualityLabel($0) },
                         size: size(of: s), languages: langs, multiAudio: reading.multi || langs.count > 1)
    }

    /// The same file offered twice (two add-ons, or the same add-on twice): same link; or the same file name; or
    /// the same quality and the same size (to the megabyte) from the same host.
    static func dedupeKey(_ r: SourceRow) -> [String] {
        var keys = [r.url.absoluteString]
        let name = r.url.lastPathComponent.lowercased()
        if name.count >= 12, name.contains(".") { keys.append("n:" + name + ":\(r.size.map { $0 / 1_048_576 } ?? -1)") }
        if let size = r.size { keys.append("s:\(r.tier.rawValue):\(size / 1_048_576):\(r.url.host ?? "")") }
        return keys
    }

    /// Ranked rows (the player's try order: original language first, fast hosts, quality), duplicates and the
    /// `removed` links (known dead before any try: expired, a web page instead of a video) left out.
    public static func rows(_ streams: [AddonStream], original: String?, removed: Set<URL> = []) -> [SourceRow] {
        var seen = Set<String>()
        var out: [SourceRow] = []
        for s in StreamRanker.rank(streams, original: original) where !removed.contains(s.url) {
            let r = row(s)
            let keys = dedupeKey(r)
            if keys.contains(where: { seen.contains($0) }) { continue }
            keys.forEach { seen.insert($0) }
            out.append(r)
        }
        return out
    }

    /// QBB2-13: the order of the picture groups for his data setting (Settings → data use). High: 4K, 1080p, 720p,
    /// lower. Balanced: 1080p, 720p, 4K, lower. Saver: 720p, lower, 1080p, 4K last.
    public static func tierOrder(_ profile: DataProfile) -> [SourceTier] {
        switch profile {
        case .best: [.uhd, .fhd, .hd, .low]
        case .balanced: [.fhd, .hd, .uhd, .low]
        case .saver: [.hd, .low, .fhd, .uhd]
        }
    }

    /// The rows with their group order following the data setting; inside one group the rank order is kept as it
    /// is (language, Arabic dub, host and the rest). Nothing is left out.
    public static func byTier(_ rows: [SourceRow], profile: DataProfile) -> [SourceRow] {
        let order = tierOrder(profile)
        return rows.enumerated().sorted { a, b in
            let ia = order.firstIndex(of: a.element.tier) ?? order.count
            let ib = order.firstIndex(of: b.element.tier) ?? order.count
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map(\.element)
    }

    /// The best row for his data setting: the first one in the setting's group order (QBB2-13: High now starts
    /// with 4K when there is one), and with "saver" the smallest 720p-or-lower file when one exists (else the
    /// smallest file).
    public static func best(_ rows: [SourceRow], profile: DataProfile = .best) -> SourceRow? {
        guard let first = rows.first else { return nil }
        switch profile {
        case .best, .balanced:
            return byTier(rows, profile: profile).first ?? first
        case .saver:
            let small = rows.filter { $0.tier >= .hd }
            let pool = small.isEmpty ? rows : small
            let sized = pool.filter { $0.size != nil }
            if let s = sized.min(by: { $0.size! < $1.size! }) { return s }
            return byTier(pool, profile: .saver).first ?? pool.first
        }
    }

    /// Groups in the setting's order (only groups that have rows), each in rank order, with the best one marked.
    public static func groups(_ rows: [SourceRow], profile: DataProfile = .best) -> [SourceGroup] {
        let pick = best(rows, profile: profile)?.id
        var groups: [SourceGroup] = []
        for t in tierOrder(profile) {
            var list = rows.filter { $0.tier == t }
            guard !list.isEmpty else { continue }
            for i in list.indices where list[i].id == pick { list[i].best = true }
            groups.append(SourceGroup(tier: t, rows: list))
        }
        return groups
    }

    /// The order the player tries links in for his data setting: the profile's best first, then the setting's
    /// group order (rank order inside each group). Every row stays.
    public static func tryOrder(_ rows: [SourceRow], profile: DataProfile) -> [SourceRow] {
        guard let b = best(rows, profile: profile) else { return rows }
        return [b] + byTier(rows, profile: profile).filter { $0.id != b.id }
    }

    /// QBB2-14: the rows of the given groups go to the end (their own order kept), the others keep theirs. Used after
    /// one 4K link timed out: the other 4K links are the likeliest to time out too. Nothing is left out.
    public static func demote(_ rows: [SourceRow], tiers: Set<SourceTier>) -> [SourceRow] {
        guard !tiers.isEmpty else { return rows }
        return rows.filter { !tiers.contains($0.tier) } + rows.filter { tiers.contains($0.tier) }
    }

    /// The same for links not tried yet: `keep` (already tried) stays in front, in its order.
    public static func demote(_ streams: [AddonStream], tiers: Set<SourceTier>, keep: Set<URL>) -> [AddonStream] {
        guard !tiers.isEmpty else { return streams }
        let front = streams.filter { keep.contains($0.url) }
        let rest = streams.filter { !keep.contains($0.url) }
        let down: (AddonStream) -> Bool = { tiers.contains(SourceTier.of($0.quality)) }
        return front + rest.filter { !down($0) } + rest.filter(down)
    }
}

/// QBB2-14: how long the player keeps trying links before it shows the list of sources.
public enum TryBudget {
    /// All tries together (the add-ons' answers included).
    public static let total: TimeInterval = 75
    /// The first link, then each one after it.
    public static let first: TimeInterval = 20
    public static let next: TimeInterval = 12

    /// The time one try gets: its own cap, never past what is left. nil when nothing is left.
    public static func timeout(attempt: Int, left: TimeInterval) -> TimeInterval? {
        guard left > 0.5 else { return nil }
        return min(left, attempt <= 1 ? first : next)
    }

    /// QBB2-19: the most one try may take in all, whatever it waits on (the link followed, an old copy closing, the
    /// player opening): its own time plus a few seconds. Past it the try is let go and the next link starts.
    public static let grace: TimeInterval = 6
    public static func hardLimit(_ timeout: TimeInterval) -> TimeInterval { max(1, timeout) + grace }
}

/// Why a source did not play, in a few words (shown dimmed in its row).
public enum SourceFailure: String, Codable, Sendable {
    /// The link's time ran out (signed links).
    case expired
    /// The link answers with a web page or an error, not a video.
    case notVideo
    /// The server refused (403/404/410/5xx).
    case refused
    /// Nothing came in time.
    case slow
    /// It opened but stopped / the file is damaged.
    case broken
}

// MARK: - Sound language (item 27: dubs are kept and shown)

/// The sound language he prefers (Settings): the film's own, or an Arabic or Turkish dub when a source has one.
public enum AudioPreference: String, Codable, CaseIterable, Sendable {
    case original, arabic, turkish

    /// ISO 639-1 of the dub, nil for the original.
    public var code: String? {
        switch self {
        case .original: nil
        case .arabic: "ar"
        case .turkish: "tr"
        }
    }

    /// The language the player ranks and picks by: the dub he wants, else the film's own.
    public func target(original: String?) -> String? { code ?? original }
}

/// What a source's sound is, for its row: the film's own, a dub in one language, several, or unknown.
public enum SourceAudio: Equatable, Sendable {
    case original, dub(String), multi, unknown

    public static func of(_ row: SourceRow, original: String?) -> SourceAudio {
        let langs = row.languages
        let o = original?.lowercased()
        if row.multiAudio && langs.count > 1 { return .multi }
        if let o, langs.contains(o) { return .original }
        let reading = LanguageTags.read(row.stream.label)
        if let first = langs.first, (o == nil || first != o) {
            return reading.dub || o != nil ? .dub(first) : .unknown
        }
        if reading.multi { return .multi }
        return .unknown
    }
}

extension AudioTrackPicker {
    /// The track in the language he prefers (a dub), else the original-language track; `.keep` when the file says
    /// nothing either way.
    public static func pick(names: [String], ids: [Int32], original: String?, preferred: AudioPreference) -> Choice {
        if let code = preferred.code {
            for (name, id) in zip(names, ids) where id >= 0 && LanguageTags.read(name).languages.contains(code) {
                return .pick(id)
            }
        }
        let r = pick(names: names, ids: ids, original: original)
        // A dub he asked for that this file does not have is not "missing": the original is fine.
        if preferred.code != nil, r == .missing { return .keep }
        return r
    }
}

// MARK: - "شغّل المدبلج العربي أول" (Settings switch, off by default)

/// When the switch is on, sources whose sound is Arabic (an Arabic dub, or Arabic among the file's tracks) go first
/// in the try order, in their own rank order; everything else keeps the usual order (original language first). With
/// no Arabic source the order is unchanged. Only the pick before playback uses it; a playing film is never switched.
public enum ArabicDubFirst {
    public static func order(_ rows: [SourceRow], on: Bool) -> [SourceRow] {
        guard on else { return rows }
        let arabic = rows.filter { $0.languages.contains("ar") }
        guard !arabic.isEmpty else { return rows }
        return arabic + rows.filter { !$0.languages.contains("ar") }
    }

    /// The sound preference the track pick uses: Arabic when the switch is on, else his usual choice.
    public static func preference(_ base: AudioPreference, on: Bool) -> AudioPreference { on ? .arabic : base }
}

// MARK: - QBB2-15: the sound track chosen before the film starts

/// The languages VLC is asked for when it opens a file (`:audio-language=`), in the same order the track pick
/// after the first frame uses: the dub he prefers, then the film's own language. VLC then starts on that track
/// itself, so the pick at the first frame finds it already playing and does not switch tracks (a switch restarts
/// VLC's sound and gave 1–2 s of silence at the start). When the file has no such track VLC starts as before and
/// the pick still switches, so nothing is lost.
public enum StartAudioLanguages {
    public static func codes(original: String?, preferred: AudioPreference) -> [String] {
        var out: [String] = []
        func add(_ raw: String?) {
            guard var c = raw?.lowercased().trimmingCharacters(in: .whitespaces), !c.isEmpty else { return }
            if c == "cn" { c = "zh" }   // the same mapping as AudioTrackPicker
            guard (2...3).contains(c.count), c.allSatisfy({ $0 >= "a" && $0 <= "z" }), !out.contains(c) else { return }
            out.append(c)
        }
        add(preferred.code)
        add(original)
        return out
    }

    /// The VLC media option, nil when there is nothing to ask for.
    public static func vlcOption(_ codes: [String]) -> String? {
        codes.isEmpty ? nil : ":audio-language=" + codes.joined(separator: ",")
    }
}
