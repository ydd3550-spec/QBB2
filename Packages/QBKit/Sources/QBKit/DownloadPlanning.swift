import Foundation

// QBB2-25: the decisions behind the downloads page's new parts (size guess, auto-pause, smart download, free space,
// Arabic subtitle pick, temp sweep), kept here so they are tested off the phone.

/// A size guess for a quality when the add-on did not say the file's size: the film's length times a typical
/// average bitrate of that quality's web files. Shown with "≈"; a real size, when known, always wins.
public enum DownloadEstimate {
    /// Typical average bitrates (megabits per second) of web releases; a guess, never a measurement.
    public static func megabitsPerSecond(_ tier: SourceTier) -> Double {
        switch tier {
        case .uhd: return 16.0
        case .fhd: return 6.0
        case .hd: return 2.5
        case .low: return 1.2
        }
    }

    /// Bytes for `runtimeMinutes` at that quality; nil with no length.
    public static func bytes(_ tier: SourceTier, runtimeMinutes: Int?) -> Int64? {
        guard let m = runtimeMinutes, m > 0 else { return nil }
        let bits = megabitsPerSecond(tier) * 1_000_000.0 * Double(m) * 60.0
        return Int64((bits / 8.0).rounded())
    }
}

/// Why running downloads are held by themselves (they continue by themselves when the reason goes away).
public enum DownloadHold: String, Codable, Sendable, Equatable {
    case battery, cellular

    /// battery: 0...1 (negative = unknown); `unplugged`: not charging and not full.
    public static func reason(battery: Float, unplugged: Bool, wifiOnly: Bool, online: Bool, cellular: Bool) -> DownloadHold? {
        if unplugged, battery >= 0, battery < 0.15 { return .battery }
        if wifiOnly, online, cellular { return .cellular }
        return nil
    }
}

/// "تنزيل ذكي": the next episodes after the one he is watching, and the smart copies he has finished.
public enum SmartDownloads {
    public struct EpisodeRef: Hashable, Sendable {
        public let season: Int
        public let episode: Int
        public init(season: Int, episode: Int) { self.season = season; self.episode = episode }
    }

    /// The `count` episodes after (season, episode), crossing into the next season (specials, season 0, skipped).
    /// `seasons`: season number → episode count (aired or announced, as TMDB lists).
    public static func next(after season: Int, _ episode: Int, seasons: [Int: Int], count: Int = 2) -> [EpisodeRef] {
        var out: [EpisodeRef] = []
        var s = season, e = episode
        let order = seasons.keys.filter { $0 >= 1 }.sorted()
        while out.count < count {
            if let n = seasons[s], e < n {
                e += 1
                out.append(EpisodeRef(season: s, episode: e))
                continue
            }
            guard let nextSeason = order.first(where: { $0 > s }), (seasons[nextSeason] ?? 0) > 0 else { break }
            s = nextSeason
            e = 0
        }
        return out
    }

    /// Smart copies (ids it made) that are saved and that he has finished: deleted to keep the room free.
    public static func finished(_ list: DownloadList, smartIDs: Set<String>, watched: (PlaybackKey) -> Bool) -> [String] {
        list.items.filter { smartIDs.contains($0.id) && $0.state == .done && watched($0.key) }.map(\.id)
    }
}

/// "تحرير المساحة": saved downloads he has finished watching, and the room they take.
public enum FreeSpace {
    public static func watched(_ list: DownloadList, watched: (PlaybackKey) -> Bool) -> (ids: [String], bytes: Int64) {
        let done = list.items.filter { $0.state == .done && watched($0.key) }
        return (done.map(\.id), done.reduce(Int64(0)) { $0 + $1.written })
    }

    /// Share of (downloads + free) taken by downloads, 0...1.
    public static func fraction(used: Int64, free: Int64) -> Double {
        let all = used + max(0, free)
        return all > 0 ? min(1, max(0, Double(used) / Double(all))) : 0
    }
}

/// A notice when a big download ends (small episodes stay quiet).
public enum DownloadNotice {
    public static let bigBytes: Int64 = 500_000_000
    public static func worthNotice(bytes: Int64) -> Bool { bytes >= bigBytes }
}

extension DownloadSubtitles {
    /// The Arabic file that best matches the film file's name (shared release words: group, source, resolution);
    /// the first Arabic one when nothing matches; nil when there is none.
    public static func bestArabic(_ subs: [AddonSubtitle], fileName: String?) -> AddonSubtitle? {
        let arabic = subs.filter { ($0.languageCode ?? $0.lang.lowercased()) == "ar" || $0.lang.lowercased().hasPrefix("ara") }
        guard !arabic.isEmpty else { return nil }
        let want = releaseWords(fileName)
        guard !want.isEmpty else { return arabic.first }
        var best = arabic[0], bestScore = -1
        for s in arabic {
            let score = releaseWords(s.release ?? s.url.lastPathComponent).intersection(want).count
            if score > bestScore { best = s; bestScore = score }
        }
        return best
    }

    static func releaseWords(_ text: String?) -> Set<String> {
        guard let text, !text.isEmpty else { return [] }
        let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let common: Set<String> = ["mkv", "mp4", "srt", "ass", "vtt", "zip", "the", "and", "of", "a"]
        return Set(parts.filter { $0.count >= 2 && !common.contains($0) })
    }
}

/// Leftover pieces of streamed films (a crash or a kill can skip their cleanup): names in the temporary folder
/// that belong to no open stream.
public enum TempSweep {
    public static let prefixes = ["qb-cache-", "qb-frame-"]

    public static func stale(_ names: [String], open tokens: Set<String>) -> [String] {
        names.filter { n in
            guard prefixes.contains(where: { n.hasPrefix($0) }) else { return false }
            if n.hasPrefix("qb-cache-") { return !tokens.contains(String(n.dropFirst("qb-cache-".count))) }
            return true
        }
    }
}
