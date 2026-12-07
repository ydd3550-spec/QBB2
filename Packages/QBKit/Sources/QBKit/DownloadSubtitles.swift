import Foundation

/// QBB2-16: the download sheet's subtitle picker. Nothing is saved with a download unless he picks it here: SubSource's
/// files first, then the subtitle add-ons' (each file once), grouped by language (Arabic, English, Turkish first),
/// numbered inside each language, any number of files in any languages picked together.
public enum DownloadSubtitles {
    /// SubSource first (its own order), then the add-ons' files, the same link once.
    public static func merge(subsource: [AddonSubtitle], addons: [AddonSubtitle]) -> [AddonSubtitle] {
        var seen = Set<URL>()
        var out: [AddonSubtitle] = []
        for s in subsource + addons where !seen.contains(s.url) {
            seen.insert(s.url)
            out.append(s)
        }
        return out
    }

    /// The language list: Arabic, English, Turkish first (when they have files), then the others with the most
    /// files first, unknown last. Each folder's items index into `list`.
    public static func languages(_ list: [AddonSubtitle]) -> [SubtitleFolder] {
        let folders = SubtitleFolders.group(languages: list.map(\.languageCode))
        let top = SubtitleMenu.top(folders)
        return top.pinned + top.others
    }

    /// "#1 AR · SubSource" (n counts from 1 inside its language).
    public static func title(number: Int, _ s: AddonSubtitle) -> String {
        "#\(number) \((s.languageCode ?? "und").uppercased()) · \(s.addonName)"
    }

    /// The file name a picked subtitle is saved under, beside the film. Never "<id>.<ext>" (that is the film's own
    /// name pattern) and never ending in ".sub" (the one subtitle older versions saved).
    public static func fileName(downloadID: String, number: Int, ext: String) -> String {
        let e = ext.lowercased()
        return "\(downloadID)~sub\(number).\(SubtitleEpisode.subtitleExtensions.contains(e) ? e : "srt")"
    }

    /// The extension to keep a file under: the one its name or link says, else srt.
    public static func ext(name: String?, url: URL) -> String {
        for raw in [name, url.lastPathComponent].compactMap({ $0 }) {
            let e = (raw as NSString).pathExtension.lowercased()
            if SubtitleEpisode.subtitleExtensions.contains(e) { return e }
        }
        return "srt"
    }

    /// His picks in the sheet (several files, any languages).
    public struct Selection: Equatable, Sendable {
        public private(set) var picked: [URL] = []
        public init() {}

        public var count: Int { picked.count }
        public var isEmpty: Bool { picked.isEmpty }
        public func contains(_ url: URL) -> Bool { picked.contains(url) }

        public mutating func toggle(_ url: URL) {
            if let i = picked.firstIndex(of: url) { picked.remove(at: i) } else { picked.append(url) }
        }

        /// How many of his picks are in one language folder (shown beside the language).
        public func count(in folder: SubtitleFolder, of list: [AddonSubtitle]) -> Int {
            folder.items.filter { $0 < list.count && picked.contains(list[$0].url) }.count
        }

        /// The picked files in the list's order (a pick no longer in the list is dropped).
        public func files(in list: [AddonSubtitle]) -> [AddonSubtitle] {
            list.filter { picked.contains($0.url) }
        }
    }

    /// The picked files of one download and how each went: a file that fails is tried once more when the film
    /// finishes; the film never waits for any of them.
    public struct Jobs: Equatable, Sendable {
        public enum State: Equatable, Sendable { case waiting, saved, retrying, failed(tries: Int) }
        public private(set) var files: [AddonSubtitle] = []
        public private(set) var states: [URL: State] = [:]

        public init(_ files: [AddonSubtitle]) {
            self.files = files
            for f in files { states[f.url] = .waiting }
        }

        /// The file's number among the picks (1-based), used in its saved name.
        public func number(_ url: URL) -> Int? { files.firstIndex { $0.url == url }.map { $0 + 1 } }

        public mutating func saved(_ url: URL) { states[url] = .saved }

        public mutating func failed(_ url: URL) {
            switch states[url] {
            case .failed(let n): states[url] = .failed(tries: n + 1)
            case .retrying: states[url] = .failed(tries: 2)
            default: states[url] = .failed(tries: 1)
            }
        }

        /// Its one more try started.
        public mutating func retrying(_ url: URL) {
            if case .failed(1) = states[url] { states[url] = .retrying }
        }

        /// Tried once and failed: one more try (when the film finishes). Never a third.
        public var retryOnce: [AddonSubtitle] {
            files.filter { if case .failed(1) = states[$0.url] { return true } else { return false } }
        }

        public var allSettled: Bool {
            files.allSatisfy { f in
                switch states[f.url] {
                case .saved: return true
                case .failed(let n): return n >= 2
                default: return false
                }
            }
        }
    }
}

/// QBB2-16: the five choices of the download sheet. Auto is the best link for his data setting; the others are the
/// best-ranked link of that picture size (480p = anything below 720p).
public enum DownloadQuality: String, CaseIterable, Sendable {
    case auto, uhd, fhd, hd, sd

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .uhd: "4K"
        case .fhd: "1080p"
        case .hd: "720p"
        case .sd: "480p"
        }
    }

    public var tier: SourceTier? {
        switch self {
        case .auto: nil
        case .uhd: .uhd
        case .fhd: .fhd
        case .hd: .hd
        case .sd: .low
        }
    }

    /// The link this choice downloads (nil: none of that size).
    public func pick(_ rows: [SourceRow], profile: DataProfile = .best) -> SourceRow? {
        guard let tier else { return SourceList.best(rows, profile: profile) }
        return rows.first { $0.tier == tier }
    }
}
