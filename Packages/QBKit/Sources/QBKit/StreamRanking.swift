import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Reads audio languages from release names ("Movie.2019.1080p.ITA.ENG", "🇮🇹 Dubbed", "Hindi ESub").
public enum LanguageTags {
    /// Words (lowercased) that name an audio language, as ISO 639-1.
    static let words: [String: String] = [
        "hindi": "hi", "hin": "hi", "tamil": "ta", "tam": "ta", "telugu": "te", "tel": "te",
        "malayalam": "ml", "mal": "ml", "kannada": "kn", "kan": "kn", "bengali": "bn", "punjabi": "pa",
        "ita": "it", "italian": "it", "italiano": "it",
        "fre": "fr", "fra": "fr", "french": "fr", "vf": "fr", "vff": "fr", "vfq": "fr", "vfi": "fr", "truefrench": "fr", "francais": "fr",
        "lat": "es", "latino": "es", "castellano": "es", "spanish": "es", "esp": "es", "spa": "es", "espanol": "es",
        "rus": "ru", "russian": "ru",
        "ger": "de", "german": "de", "deu": "de", "deutsch": "de",
        "por": "pt", "portuguese": "pt", "dublado": "pt", "ptbr": "pt",
        "tur": "tr", "turkish": "tr", "turkce": "tr", "trdublaj": "tr", "تركي": "tr", "التركية": "tr",
        "kor": "ko", "korean": "ko", "한국어": "ko",
        "jpn": "ja", "japanese": "ja", "jap": "ja",
        "ara": "ar", "arabic": "ar", "arab": "ar", "العربية": "ar", "عربي": "ar",
        "eng": "en", "english": "en",
        "chi": "zh", "chinese": "zh", "mandarin": "zh", "zho": "zh", "cantonese": "zh",
        "pol": "pl", "polish": "pl", "ukr": "uk", "ukrainian": "uk",
        "tha": "th", "thai": "th", "vie": "vi", "vietnamese": "vi", "indonesian": "id",
        "dutch": "nl", "swedish": "sv", "danish": "da", "norwegian": "no", "persian": "fa", "farsi": "fa",
        "hebrew": "he", "greek": "el", "czech": "cs", "hungarian": "hu", "romanian": "ro"
    ]
    static let dubWords: Set<String> = ["dub", "dubs", "dubbed", "dublado", "doblado", "doppiato", "lektor", "dublaj", "dublajli",
                                        "مدبلج", "مدبلجة", "دبلجة", "دوبلاج"]
    /// QBB2-16: words that by themselves mean an ARABIC dub (Arabic-script "مدبلج" is always Arabic; "ArDub").
    static let arabicDubWords: Set<String> = ["مدبلج", "مدبلجة", "مدبلجه", "المدبلج", "المدبلجة", "دبلجة", "دبلجه", "دوبلاج",
                                              "بالعربي", "ardub", "arabdub", "arabicdub", "dubarabic", "arabicdubbed"]
    /// QBB2-16: "سوري" / "Syrian" next to a dub word (the Syrian dub of Turkish series) is Arabic.
    static let syrianWords: Set<String> = ["سوري", "سورية", "سوريه", "السوري", "السورية", "syrian", "syria"]
    /// A plain subtitle word right after a language ("Eng Subs") makes that language the subtitles, not the audio.
    /// ESub / MSub name their own subtitle language, so "Hindi ESub" is Hindi audio.
    static let plainSubWords: Set<String> = ["sub", "subs", "subbed", "subtitle", "subtitles", "softsub", "hardsub", "altyazi", "altyazili", "مترجم", "مترجمة"]
    static let multiWords: Set<String> = ["multi", "multiaudio", "dual"]
    /// Flag country → language.
    static let flags: [String: String] = [
        "IT": "it", "FR": "fr", "ES": "es", "MX": "es", "AR": "es", "RU": "ru", "DE": "de", "IN": "hi", "BR": "pt",
        "PT": "pt", "TR": "tr", "GB": "en", "US": "en", "JP": "ja", "KR": "ko", "SA": "ar", "EG": "ar", "AE": "ar",
        "CN": "zh", "TW": "zh", "HK": "zh", "PL": "pl", "UA": "uk", "TH": "th", "VN": "vi", "IR": "fa", "IL": "he"
    ]

    public struct Reading: Equatable, Sendable {
        public var languages: Set<String> = []
        public var dub = false
        public var multi = false
    }

    /// Tokens: letters and digits, lowercased, accents folded.
    static func tokens(_ text: String) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.split { !($0.isLetter || $0.isNumber) }.map { String($0) }
    }

    public static func read(_ text: String) -> Reading {
        var r = Reading()
        let t = tokens(text)
        var syrian = false
        for (i, w) in t.enumerated() {
            if multiWords.contains(w) { r.multi = true }
            if dubWords.contains(w) { r.dub = true }
            // QBB2-16: Arabic dubs as release names write them ("مدبلج", "مدبلج سوري", "دبلجة سورية", "AR-Dub",
            // "ArDub", "Dub AR", "Dubbed Arabic").
            if arabicDubWords.contains(w) { r.dub = true; r.languages.insert("ar") }
            if syrianWords.contains(w) { syrian = true }
            if w == "ar", (i + 1 < t.count && dubWords.contains(t[i + 1])) || (i > 0 && dubWords.contains(t[i - 1])) {
                r.dub = true
                r.languages.insert("ar")
            }
            guard let lang = words[w] else { continue }
            // "Eng Subs", "English subtitles": a subtitle language, not the audio.
            if i + 1 < t.count, plainSubWords.contains(t[i + 1]) { continue }
            r.languages.insert(lang)
        }
        if syrian && r.dub { r.languages.insert("ar") }
        // Flag emojis: two regional indicator letters.
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i + 1 < scalars.count {
            let a = scalars[i].value, b = scalars[i + 1].value
            if (0x1F1E6...0x1F1FF).contains(a), (0x1F1E6...0x1F1FF).contains(b) {
                let code = String(UnicodeScalar(UInt8(a - 0x1F1E6 + 65))) + String(UnicodeScalar(UInt8(b - 0x1F1E6 + 65)))
                if let lang = flags[code] { r.languages.insert(lang) }
                i += 2
            } else {
                i += 1
            }
        }
        return r
    }
}

/// Orders the links: original language first, then unlabeled, then multi-audio, then dubbed (QBB2-10: dubbed links
/// are kept at the end instead of dropped, so a file with the sound track he wants is never hidden). Within a class:
/// 1080p, 4K, 720p, unlabeled, then lower (sized for a phone).
public enum StreamRanker {
    public enum Audio: Int, Comparable, Sendable {
        case original = 0, unknown = 1, multi = 2, dubbed = 3
        public static func < (a: Audio, b: Audio) -> Bool { a.rawValue < b.rawValue }
    }

    public static func audio(of stream: AddonStream, original: String?) -> Audio {
        let r = LanguageTags.read(stream.label)
        let o = original?.lowercased()
        guard let o, !o.isEmpty else { return r.dub ? .dubbed : .unknown }
        let hasOriginal = r.languages.contains(o)
        // QBB2-16: a dub into exactly the wanted language (an Arabic dub when Arabic sound is wanted) is that sound.
        if r.dub { return hasOriginal ? (r.languages == [o] ? .original : .multi) : .dubbed }
        if hasOriginal { return .original }
        if r.multi { return .multi }
        return r.languages.isEmpty ? .unknown : .dubbed
    }

    static func qualityRank(_ q: Int?) -> Int {
        switch q {
        case 1080: 0
        case 2160: 1
        case 720: 2
        case nil: 3
        default: 4
        }
    }

    /// How quickly and reliably a host starts: 0 = PixelDrain (permanent) and FSL (8 h links), 1 = everything else
    /// (FSLv2 links often expire while the add-on still serves them), 2 = HubCloud / "Download Only" (mostly dead).
    public static func hostTier(_ s: AddonStream) -> Int {
        let host = (s.url.host ?? "").lowercased()
        let t = LanguageTags.tokens(s.label)
        let joined = " " + t.joined(separator: " ") + " "
        if host.contains("hubcloud") || host.contains("gpdl.") || t.contains("hubcloud") || joined.contains(" download only ") {
            return 2
        }
        if host.contains("pixeldrain") || t.contains("pixeldrain") || t.contains("fsl") { return 0 }
        return 1
    }

    /// Original language first (dubbed last), then the fast hosts, then quality; HubCloud and "Download Only" links
    /// go after everything else.
    public static func rank(_ streams: [AddonStream], original: String?) -> [AddonStream] {
        var seen = Set<URL>()
        let scored = streams.enumerated().compactMap { i, s -> (AddonStream, Audio, Int, Int, Int)? in
            guard seen.insert(s.url).inserted else { return nil }
            return (s, audio(of: s, original: original), qualityRank(s.quality), i, hostTier(s))
        }
        return scored.sorted { a, b in
            let la = a.4 == 2, lb = b.4 == 2
            if la != lb { return lb }
            if a.1 != b.1 { return a.1 < b.1 }
            if a.4 != b.4 { return a.4 < b.4 }
            if a.2 != b.2 { return a.2 < b.2 }
            return a.3 < b.3
        }.map(\.0)
    }
}

/// Picks the audio track in the original language from the player's track names ("Track 2 - [English]").
public enum AudioTrackPicker {
    public enum Choice: Equatable, Sendable {
        /// Switch to this track id.
        case pick(Int32)
        /// Nothing to go on (unlabeled tracks or unknown original): keep what plays.
        case keep
        /// Every track is labeled and none is the original language.
        case missing
    }

    public static func pick(names: [String], ids: [Int32], original: String?) -> Choice {
        guard var o = original?.lowercased(), !o.isEmpty else { return .keep }
        if o == "cn" { o = "zh" }   // TMDB gives Cantonese films "cn"; tracks are read as zh
        var labeled = 0
        for (name, id) in zip(names, ids) where id >= 0 {
            let langs = LanguageTags.read(name).languages
            if langs.isEmpty { continue }
            labeled += 1
            if langs.contains(o) { return .pick(id) }
        }
        let real = zip(names, ids).filter { $0.1 >= 0 }.count
        return labeled > 0 && labeled == real ? .missing : .keep
    }
}

/// The sources panel shows sources a batch at a time: the first add-on that answered first, each add-on's links in
/// rank order, at most `size` per batch; "جرّب مصدر ثاني" appends the next batch.
public enum SourceBatches {
    public static func make(ranked: [AddonStream], addonOrder: [String], size: Int = 6) -> [[AddonStream]] {
        guard size > 0, !ranked.isEmpty else { return [] }
        var order = addonOrder
        for s in ranked where !order.contains(s.addonID) { order.append(s.addonID) }
        var out: [[AddonStream]] = []
        for id in order {
            let mine = ranked.filter { $0.addonID == id }
            var i = 0
            while i < mine.count {
                out.append(Array(mine[i..<min(mine.count, i + size)]))
                i += size
            }
        }
        return out
    }

    /// "4K", "1080p", "720p", "480p", or "Auto" when the add-on does not say.
    public static func qualityLabel(_ q: Int?) -> String {
        switch q {
        case .some(let v) where v >= 2160: "4K"
        case .some(let v): "\(v)p"
        case .none: "Auto"
        }
    }
}

/// Quick checks on a link before the player opens it.
public enum LinkCheck {
    /// A presigned link (X-Amz-Date + X-Amz-Expires) whose time is up, with a 60 s margin. False when it says nothing.
    public static func expired(_ url: URL, now: Date = Date()) -> Bool {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        func value(_ name: String) -> String? { items.first { $0.name.lowercased() == name.lowercased() }?.value }
        guard let stamp = value("X-Amz-Date"), let seconds = value("X-Amz-Expires").flatMap(Double.init) else { return false }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        guard let signed = f.date(from: stamp) else { return false }
        return now >= signed.addingTimeInterval(seconds - 60)
    }

    /// What an HTTP answer to a small Range request means: 2xx (and 416 past the end) is alive; any other 4xx/5xx
    /// is dead; nil (no answer in time) is unknown.
    public enum Verdict: Equatable, Sendable { case alive, dead, unknown }

    /// A 2xx answer that is a web page or JSON (text/html, application/json) is dead: it is not a video file
    /// (HubCloud "drive" pages, error JSON), and VLC would only fail on it.
    public static func verdict(status: Int?, contentType: String? = nil) -> Verdict {
        guard let status else { return .unknown }
        if (200..<300).contains(status) {
            let t = (contentType ?? "").lowercased().trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("text/html") || t.hasPrefix("application/json") || t.hasPrefix("application/xhtml") { return .dead }
            return .alive
        }
        if status == 416 { return .alive }
        // QBB2-14: busy or rate-limited (timeout, too early, too many requests, unavailable) says nothing about the
        // file: probing many links on one host at once draws these, and they must not remove good links.
        if busyStatuses.contains(status) { return .unknown }
        if status >= 400 { return .dead }
        return .unknown
    }
}

// MARK: QBB2-13: page links

extension LinkCheck {
    /// Bytes asked for by the quick check (one request: the answer's head is also read, so a web page sent with a
    /// video-looking type is caught).
    public static let headBytes = 1024

    /// What the quick check read: the status, type and full size the host gave, and the first bytes of the body.
    public struct Head: Sendable, Equatable {
        public var status: Int?
        public var contentType: String?
        public var size: Int64?
        public var head: Data
        /// QBB2-14: the link the answer finally came from, after redirects (nil when there was no answer).
        public var finalURL: URL?

        public init(status: Int?, contentType: String?, size: Int64?, head: Data, finalURL: URL? = nil) {
            self.status = status
            self.contentType = contentType
            self.size = size
            self.head = head
            self.finalURL = finalURL
        }
    }

    /// True when an answer that looks alive is really a web page or an error message, not a video: the body starts
    /// like HTML or JSON whatever type the host claimed, or the whole "file" is tiny (under 64 KB) and is not a
    /// playlist (HLS starts with #EXTM3U; .m3u8 / .mpd links are never judged by size).
    public static func isPage(head: Data, contentType: String?, size: Int64?, url: URL?) -> Bool {
        var text = String(decoding: head.prefix(512), as: UTF8.self)
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("#extm3u") { return false }
        if text.hasPrefix("<!doctype html") || text.hasPrefix("<html") || text.hasPrefix("<head") || text.hasPrefix("<body")
            || text.hasPrefix("<!--") || text.hasPrefix("<script") { return true }
        if text.hasPrefix("<?xml"), text.contains("<html") { return true }
        if text.hasPrefix("{\"") || text.hasPrefix("[{") || text.hasPrefix("{ \"") { return true }
        let ext = url?.pathExtension.lowercased() ?? ""
        let t = (contentType ?? "").lowercased()
        let playlist = ["m3u8", "m3u", "mpd"].contains(ext) || t.contains("mpegurl") || t.contains("dash+xml")
        if !playlist, let size, size > 0, size < 64 * 1024 { return true }
        return false
    }

    /// The verdict with the body's head looked at too: a 2xx answer that is a page is dead.
    public static func verdict(_ h: Head, url: URL?) -> Verdict {
        let v = verdict(status: h.status, contentType: h.contentType)
        guard v == .alive, let s = h.status, (200..<300).contains(s) else { return v }
        return isPage(head: h.head, contentType: h.contentType, size: h.size, url: url) ? .dead : .alive
    }

    /// One small request (bytes 0-1023) with the given headers: status, type, size and the first bytes. nil status
    /// when the host did not answer in time.
    public static func readHead(url: URL, headers: [String: String], session: URLSession, timeout: TimeInterval) async -> Head {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("bytes=0-\(headBytes - 1)", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        #if canImport(FoundationNetworking)
        // Linux (unit tests only): no async byte stream, read the small range whole.
        guard let (data, resp) = try? await session.data(for: req) else {
            return Head(status: nil, contentType: nil, size: nil, head: Data())
        }
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode
        var size = MiniHTTP.totalSize(contentRange: http?.value(forHTTPHeaderField: "Content-Range"))
        if size == nil, status == 200, resp.expectedContentLength > 0 { size = resp.expectedContentLength }
        return Head(status: status, contentType: http?.value(forHTTPHeaderField: "Content-Type"), size: size,
                    head: data.prefix(headBytes), finalURL: resp.url)
        #else
        guard let result = try? await session.bytes(for: req) else {
            return Head(status: nil, contentType: nil, size: nil, head: Data())
        }
        let (bytes, resp) = result
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode
        var size = MiniHTTP.totalSize(contentRange: http?.value(forHTTPHeaderField: "Content-Range"))
        if size == nil, status == 200, resp.expectedContentLength > 0 { size = resp.expectedContentLength }
        var head = Data()
        head.reserveCapacity(headBytes)
        do {
            for try await b in bytes {
                head.append(b)
                if head.count >= headBytes { break }
            }
        } catch {}
        bytes.task.cancel()
        return Head(status: status, contentType: http?.value(forHTTPHeaderField: "Content-Type"), size: size, head: head,
                    finalURL: resp.url)
        #endif
    }
}

// MARK: QBB2-14: busy hosts, debrid links

extension LinkCheck {
    /// Answers that mean "busy / slow down", not "gone": treated as unknown, never dead.
    public static let busyStatuses: Set<Int> = [408, 425, 429, 503]

    /// Debrid services an add-on (Torrentio and the like) names in its resolve links.
    public static let debridNames = ["realdebrid", "alldebrid", "premiumize", "debridlink", "torbox", "easydebrid", "offcloud", "putio"]

    /// A link that asks an add-on to fetch a torrent through a debrid service (".../resolve/realdebrid/<key>/<hash>/...").
    /// Each request to it makes the service add the torrent, so it is never probed, and it is followed only once.
    public static func isDebridResolve(_ url: URL) -> Bool {
        let p = url.path.lowercased()
        guard let r = p.range(of: "/resolve/") else { return false }
        let rest = p[r.upperBound...]
        return debridNames.contains { rest.hasPrefix($0 + "/") }
    }

    /// The debrid service a resolve link names, as the service writes its name ("Real-Debrid"); nil for other links.
    public static func debridService(of url: URL) -> String? {
        let p = url.path.lowercased()
        guard isDebridResolve(url), let r = p.range(of: "/resolve/") else { return nil }
        let rest = p[r.upperBound...]
        let names = ["realdebrid": "Real-Debrid", "alldebrid": "AllDebrid", "premiumize": "Premiumize",
                     "debridlink": "Debrid-Link", "torbox": "TorBox", "easydebrid": "EasyDebrid", "offcloud": "Offcloud",
                     "putio": "Put.io"]
        return debridNames.first { rest.hasPrefix($0 + "/") }.flatMap { names[$0] }
    }

    /// A torrent link of the app's own (magnet), played through his debrid service.
    public static func isMagnet(_ url: URL) -> Bool { url.scheme?.lowercased() == "magnet" }

    /// A torrent source of either kind (a debrid resolve link or a magnet).
    public static func isTorrent(_ url: URL) -> Bool { isMagnet(url) || isDebridResolve(url) }

    /// Torrentio's stand-in videos ("downloading", "failed download", "limits exceeded"...): the torrent is not ready
    /// on the debrid service, so the link is skipped instead of "playing" a notice.
    public static func isDebridPlaceholder(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host.hasSuffix("strem.fun") else { return false }
        return url.path.lowercased().hasPrefix("/videos/")
    }
}

/// Smooths a flickering on/off reading (the player's "buffering"): it turns on only after it has been on for
/// `onAfter` seconds, and off only after it has been off for `offAfter` seconds.
public struct Debounced: Sendable {
    public private(set) var value = false
    private var raw = false
    private var since: Date?
    public let onAfter: TimeInterval
    public let offAfter: TimeInterval

    public init(onAfter: TimeInterval, offAfter: TimeInterval) {
        self.onAfter = onAfter
        self.offAfter = offAfter
    }

    /// Feeds one reading; returns the smoothed value.
    @discardableResult
    public mutating func feed(_ reading: Bool, at now: Date = Date()) -> Bool {
        if reading != raw {
            raw = reading
            since = now
        }
        if raw != value, let since, now.timeIntervalSince(since) >= (raw ? onAfter : offAfter) {
            value = raw
        }
        return value
    }

    public mutating func reset() {
        value = false
        raw = false
        since = nil
    }
}
