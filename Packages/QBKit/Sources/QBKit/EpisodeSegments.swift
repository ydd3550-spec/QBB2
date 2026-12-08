import Foundation

/// QBB2-16: where an episode's intro, recap and credits are (for "تخطي المقدمة" and "الحلقة الجاية"). Two free,
/// keyless sources: TheIntroDB first, IntroDB (api.introdb.app) to fill what it lacks. Times are seconds.
public struct EpisodeSegments: Equatable, Sendable {
    public struct Span: Equatable, Sendable {
        public let start: Double
        /// nil: runs to the end of the file (credits).
        public let end: Double?
        public init(start: Double, end: Double?) { self.start = start; self.end = end }
    }

    public var intro: [Span] = []
    public var recap: [Span] = []
    public var credits: [Span] = []
    public var preview: [Span] = []

    public init(intro: [Span] = [], recap: [Span] = [], credits: [Span] = [], preview: [Span] = []) {
        self.intro = intro; self.recap = recap; self.credits = credits; self.preview = preview
    }

    public var isEmpty: Bool { intro.isEmpty && recap.isEmpty && credits.isEmpty && preview.isEmpty }

    /// Each kind from the first source that has it, else from the second.
    public static func merge(_ first: EpisodeSegments?, _ second: EpisodeSegments?) -> EpisodeSegments {
        let a = first ?? EpisodeSegments(), b = second ?? EpisodeSegments()
        return EpisodeSegments(intro: a.intro.isEmpty ? b.intro : a.intro,
                               recap: a.recap.isEmpty ? b.recap : a.recap,
                               credits: a.credits.isEmpty ? b.credits : a.credits,
                               preview: a.preview.isEmpty ? b.preview : a.preview)
    }

    public enum Skip: Equatable, Sendable { case intro, recap }

    /// The part he can skip at this second, and where it ends (intro before recap when both cover it). A part with
    /// no end, or one shorter than 3 s, or one already within its last second, is not offered.
    public func skippable(at t: Double) -> (kind: Skip, end: Double)? {
        for (kind, spans) in [(Skip.intro, intro), (.recap, recap)] {
            for s in spans {
                guard let end = s.end, end - s.start >= 3, t >= s.start, t < end - 1 else { continue }
                return (kind, end)
            }
        }
        return nil
    }

    /// QBB2-22: the named part at this second, for the scrub bubble (intro, recap, end credits).
    public enum Part: Equatable, Sendable { case intro, recap, credits }

    public func part(at t: Double, duration: Double) -> Part? {
        func inside(_ spans: [Span]) -> Bool {
            spans.contains { s in t >= s.start && t < (s.end ?? (duration > 0 ? duration + 1 : .infinity)) }
        }
        if inside(intro) { return .intro }
        if inside(recap) { return .recap }
        if let c = creditsStart(duration: duration), t >= c { return .credits }
        return nil
    }

    /// QBB2-22: how far into the part he can skip (0 ... 1), for the thin line inside "تخطي المقدمة".
    public func skipProgress(at t: Double) -> Double? {
        for spans in [intro, recap] {
            for s in spans {
                guard let end = s.end, end - s.start >= 3, t >= s.start, t < end - 1 else { continue }
                return min(1, max(0, (t - s.start) / (end - s.start)))
            }
        }
        return nil
    }

    /// When the credits start (the earliest credits part in the last half of the file, when the length is known).
    public func creditsStart(duration: Double) -> Double? {
        let starts = credits.map(\.start).filter { duration <= 0 || ($0 > duration * 0.5 && $0 < duration) }
        return starts.min()
    }
}

/// QBB2-16: where "الحلقة الجاية" appears: at the credits, else the last 15 s (QBB2-22; was 30) - never in the first
/// half, never on a file shorter than 2 minutes or of unknown length. Both places are inside AwayRecovery's real end.
public enum NextEpisodePrompt {
    public static let fallbackLead: Double = 15
    public static let countdown: Double = 10

    public static func start(segments: EpisodeSegments?, duration: Double) -> Double? {
        guard duration >= 120 else { return nil }
        if let c = segments?.creditsStart(duration: duration), duration - c >= 5 { return c }
        return duration - fallbackLead
    }

    /// QBB2-22: the card may count / play the next episode only at a real end of a healthy film: never while the
    /// film is being opened again (a dead link), never on an "ended" that came with time left (AwayRecovery).
    public static func allowed(time: Double, duration: Double, creditsStart: Double?, reopening: Bool) -> Bool {
        guard !reopening, duration >= 120 else { return false }
        return AwayRecovery.isRealEnd(time: time, duration: duration, creditsStart: creditsStart)
    }

    /// The next episode: the same season's next one, else the first of the next season; none after the last one.
    /// `seasons` is every season's number and episode count (season 0 = specials, never moved into). When the
    /// seasons are unknown the next number is assumed (the end card did that before).
    public static func next(season s: Int, episode e: Int, seasons: [(number: Int, episodes: Int)]) -> (season: Int, episode: Int)? {
        if seasons.isEmpty { return (s, e + 1) }
        if let this = seasons.first(where: { $0.number == s }), e < this.episodes { return (s, e + 1) }
        guard s > 0 else { return nil }
        if let n = seasons.filter({ $0.number > s && $0.episodes > 0 }).min(by: { $0.number < $1.number }) { return (n.number, 1) }
        return nil
    }
}

public enum SegmentAPI {
    public static func theIntroDB(imdb: String, season: Int?, episode: Int?, durationMs: Int? = nil) -> URL? {
        var c = URLComponents(string: "https://api.theintrodb.org/v3/media")
        c?.queryItems = query(imdb: imdb, season: season, episode: episode) + (durationMs.map { [URLQueryItem(name: "duration_ms", value: "\($0)")] } ?? [])
        return c?.url
    }

    public static func introDB(imdb: String, season: Int?, episode: Int?) -> URL? {
        var c = URLComponents(string: "https://api.introdb.app/segments")
        c?.queryItems = query(imdb: imdb, season: season, episode: episode)
        return c?.url
    }

    private static func query(imdb: String, season: Int?, episode: Int?) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "imdb_id", value: imdb)]
        if let season { q.append(URLQueryItem(name: "season", value: "\(season)")) }
        if let episode { q.append(URLQueryItem(name: "episode", value: "\(episode)")) }
        return q
    }

    private static func ms(_ v: Any?) -> Double? {
        switch v {
        case let i as Int: return Double(i) / 1000
        case let d as Double: return d / 1000
        case let n as NSNumber: return n.doubleValue / 1000
        default: return nil
        }
    }

    private static func span(_ o: Any?, openEnd: Bool) -> EpisodeSegments.Span? {
        guard let d = o as? [String: Any] else { return nil }
        let start = ms(d["start_ms"]) ?? 0
        let end = ms(d["end_ms"])
        if end == nil && !openEnd { return nil }
        if let end, end <= start { return nil }
        return EpisodeSegments.Span(start: max(0, start), end: end)
    }

    /// TheIntroDB: {intro:[{start_ms,end_ms}], recap:[…], credits:[{start_ms,end_ms|null}], preview:[…]};
    /// {"code":"no_submissions"} (or anything else) → nil.
    public static func parseTheIntroDB(_ data: Data) -> EpisodeSegments? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["code"] == nil else { return nil }
        func list(_ k: String, openEnd: Bool) -> [EpisodeSegments.Span] {
            ((o[k] as? [Any]) ?? []).compactMap { span($0, openEnd: openEnd) }.sorted { $0.start < $1.start }
        }
        let s = EpisodeSegments(intro: list("intro", openEnd: false), recap: list("recap", openEnd: false),
                                credits: list("credits", openEnd: true), preview: list("preview", openEnd: true))
        return s.isEmpty ? nil : s
    }

    /// IntroDB: intro / recap / outro each one object with start_ms / end_ms, or null.
    public static func parseIntroDB(_ data: Data) -> EpisodeSegments? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func one(_ k: String, openEnd: Bool) -> [EpisodeSegments.Span] { span(o[k], openEnd: openEnd).map { [$0] } ?? [] }
        let s = EpisodeSegments(intro: one("intro", openEnd: false), recap: one("recap", openEnd: false),
                                credits: one("outro", openEnd: true))
        return s.isEmpty ? nil : s
    }
}
