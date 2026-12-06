import Foundation

// QBB2-10: the small "4K" badge on the details page. It shows only when one of his add-ons has a stream whose
// name, title, description or file name says 2160p, 4K or UHD. Words that only look like it (1080p, 4Kids,
// a site called 4kHdHub, a 2160 MB file size) never count.

public enum UHDMatcher {
    /// Each pattern is checked on the lowercased text. A "separator" is anything that is not a letter or a digit,
    /// so dots, dashes, brackets, spaces and underscores in file names all split words.
    private static let patterns: [NSRegularExpression] = [
        // 2160p / 2160i (not 12160p, not a bare 2160 that may be a size).
        #"(?<![0-9])2160[pi](?![a-z0-9])"#,
        // 3840x2160 / 3840 × 2160.
        #"(?<![0-9])3840\s*[x×]\s*2160(?![0-9])"#,
        // 4K as its own word (4K, 4K HDR, Movie.4K.mkv, [4K]); not 4Kids, 4kHdHub, 14K, 4KB.
        #"(?<![a-z0-9])4k(?![a-z0-9])"#,
        // UHD as its own word, or the usual UHDRip / UHDBD / UHDTV / UHDRemux file tags.
        #"(?<![a-z0-9])uhd(?:rip|bd|tv|remux)?(?![a-z0-9])"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// True when the text says the picture is 4K.
    public static func matches(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let t = text.lowercased()
        let range = NSRange(t.startIndex..., in: t)
        return patterns.contains { $0.firstMatch(in: t, options: [], range: range) != nil }
    }

    /// True when the stream's name, title (which holds the add-on's description when it gave no title) or
    /// file name says 4K.
    public static func matches(_ stream: AddonStream) -> Bool {
        matches(stream.name) || matches(stream.title) || matches(stream.fileName ?? "")
    }

    /// True when any of the streams is 4K.
    public static func any(_ streams: [AddonStream]) -> Bool {
        streams.contains { matches($0) }
    }
}

/// Which episode the badge check asks about for a series: the one he played last when there is one, otherwise
/// episode 1 of the first real season (season 0 is specials). Films ask with no episode.
public enum UHDQuery {
    public static func episode(kind: MediaKind, seasons: [Int], last: (season: Int, episode: Int)?) -> (season: Int, episode: Int)? {
        guard kind == .tv else { return nil }
        if let last { return last }
        guard let first = seasons.first(where: { $0 > 0 }) ?? seasons.first else { return nil }
        return (first, 1)
    }
}
