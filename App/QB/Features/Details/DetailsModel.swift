import SwiftUI
import UIKit
import QBKit

/// Details data: cached copy first (instant), then a refresh. Episodes load per season.
@MainActor
final class DetailsModel: ObservableObject {
    @Published private(set) var details: MediaDetails?
    @Published private(set) var error: String?
    @Published var season: Int?
    @Published private(set) var episodes: [Int: [Episode]] = [:]
    @Published private(set) var episodesError: [Int: String] = [:]
    /// QBB2-10: true when one of his add-ons has a 4K stream of this title (the small 4K badge under the title).
    @Published private(set) var has4K = false

    let item: MediaItem
    private let tmdb: TMDBClient

    init(item: MediaItem, tmdb: TMDBClient) {
        self.item = item
        self.tmdb = tmdb
        // Only an already-decoded copy is used here (a dictionary lookup). Reading and decoding the cached JSON
        // used to happen right here, on the main thread, while the page was being presented.
        if let ready = DetailsMemory.get(tmdb, item.kind, item.tmdbID) {
            details = ready
            season = ready.seasons.first?.number
        }
    }

    func load() async {
        let tmdb = self.tmdb, kind = item.kind, id = item.tmdbID
        if details == nil {
            // Cached copy (any age), read and decoded off the main thread; the page is already on screen.
            let cached = await Task.detached(priority: .userInitiated) { () -> MediaDetails? in tmdb.cachedDetails(kind, id) }.value
            if let cached, details == nil {
                withAnimation(Motion.fade) { details = cached }
                if season == nil { season = cached.seasons.first?.number }
                DetailsMemory.put(tmdb, kind, id, cached)
            }
        }
        do {
            let d = try await tmdb.details(kind, id, maxAge: Services.Age.details)
            if d != details {
                // A fresher copy of a page already on screen is swapped in place (a fade there only kept the card
                // animating after it landed); a page that was waiting for its data still fades it in.
                if details == nil { withAnimation(Motion.fade) { details = d } } else { details = d }
            }
            DetailsMemory.put(tmdb, kind, id, d)
            error = nil
            if season == nil { season = d.seasons.first?.number }
            if let s = season { await loadSeason(s) }
            prefetchSimilar(d)
        } catch {
            if details == nil { self.error = Services.message(error) }
        }
    }

    func loadSeason(_ number: Int) async {
        guard item.kind == .tv else { return }
        if episodes[number] == nil, let cached = tmdb.cachedEpisodes(item.tmdbID, number) { episodes[number] = cached }
        do {
            let eps = try await tmdb.episodes(item.tmdbID, number, maxAge: Services.Age.details)
            if eps != episodes[number] { episodes[number] = eps }
            episodesError[number] = nil
        } catch {
            if episodes[number] == nil { episodesError[number] = Services.message(error) }
        }
    }

    // MARK: 4K badge

    /// What the 4K check asks about: a film at once; a series once its seasons are known (the episode he played
    /// last, else episode 1 of the first season). Nil while it cannot ask yet. The page's task restarts on a change.
    var uhdTarget: (season: Int?, episode: Int?)? {
        guard item.kind == .tv else { return (nil, nil) }
        guard let seasons = details?.seasons else { return nil }
        let last = PlaybackServices.resume.lastEpisode(tvID: item.tmdbID)
        let lastPair: (season: Int, episode: Int)? = {
            guard let s = last?.season, let e = last?.episode else { return nil }
            return (s, e)
        }()
        guard let e = UHDQuery.episode(kind: .tv, seasons: seasons.map(\.number), last: lastPair) else { return nil }
        return (e.season, e.episode)
    }

    /// The same as `uhdTarget`, as a value the page's task can follow.
    var uhdTargetID: String? {
        uhdTarget.map { "\($0.season ?? -1)|\($0.episode ?? -1)" }
    }

    /// Asks his add-ons, off the main thread, whether any stream of this title is 4K. Never blocks the page; stops
    /// when the page closes (the task is cancelled); the answer is kept per title for the session. With no add-ons,
    /// or no answer, the badge simply never shows.
    func checkUHD() async {
        guard let target = uhdTarget else { return }
        let addons = (AddonsStore.current?.enabled ?? []).filter { $0.manifest.hasStreams }
        guard !addons.isEmpty else { return }
        let key = "\(item.kind.rawValue)|\(item.tmdbID)|" + addons.map(\.id).sorted().joined(separator: ",")
        if let known = UHDMemory.get(key) {
            if known != has4K { withAnimation(Motion.fade) { has4K = known } }
            return
        }
        guard let result = await UHDProbe.run(item: item, season: target.season, episode: target.episode, addons: addons,
                                               tmdb: tmdb, client: PlaybackServices.addonClient),
              !Task.isCancelled else { return }
        // A "no" is kept only when at least one add-on really answered (a dropped connection is asked again later).
        if result.found || result.answered { UHDMemory.put(key, result.found) }
        if result.found, !has4K { withAnimation(Motion.fade) { has4K = true } }
    }

    /// Warm the first similar posters (they are a likely next tap).
    private func prefetchSimilar(_ d: MediaDetails) {
        let w = DetailsMetrics.gridPoster
        let urls = d.similar.prefix(6).compactMap { TMDBImage.url($0.posterPath, .poster, pixelWidth: Screen.pixels(w)) }
        ImagePipeline.shared.prefetch(urls, pixel: Screen.pixels(w * 1.5))
    }
}

/// Decoded Details kept in memory for the session (filled by the card prefetch and by each page), so a page
/// opens with its full data in the first frame without touching the disk or decoding JSON on the main thread.
@MainActor
enum DetailsMemory {
    private static var store: [String: MediaDetails] = [:]
    private static var order: [String] = []
    private static let limit = 80

    private static func key(_ tmdb: TMDBClient, _ kind: MediaKind, _ id: Int) -> String {
        "\(tmdb.language)|\(kind.rawValue)|\(id)"
    }

    static func get(_ tmdb: TMDBClient, _ kind: MediaKind, _ id: Int) -> MediaDetails? {
        store[key(tmdb, kind, id)]
    }

    static func put(_ tmdb: TMDBClient, _ kind: MediaKind, _ id: Int, _ d: MediaDetails) {
        let k = key(tmdb, kind, id)
        if store[k] == nil {
            order.append(k)
            if order.count > limit { store[order.removeFirst()] = nil }
        }
        store[k] = d
    }
}

/// The 4K answer per title (and set of add-ons) for this session.
@MainActor
enum UHDMemory {
    private static var store: [String: Bool] = [:]
    static func get(_ key: String) -> Bool? { store[key] }
    static func put(_ key: String, _ value: Bool) {
        if store.count > 300 { store = [:] }
        store[key] = value
    }
}

/// The 4K check itself: his add-ons asked at once on a background thread (each with its own time limit), stopping at
/// the first 4K stream. Nil when it was cancelled (the page closed).
enum UHDProbe {
    static func run(item: MediaItem, season: Int?, episode: Int?, addons: [InstalledAddon], tmdb: TMDBClient,
                    client: AddonClient) async -> (found: Bool, answered: Bool)? {
        let work = Task.detached(priority: .utility) {
            await search(item: item, season: season, episode: episode, addons: addons, tmdb: tmdb, client: client)
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func search(item: MediaItem, season: Int?, episode: Int?, addons: [InstalledAddon], tmdb: TMDBClient,
                               client: AddonClient) async -> (found: Bool, answered: Bool)? {
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        if Task.isCancelled { return nil }
        // The same ids the download list asks with: IMDb first, TMDB for add-ons that know it.
        var jobs: [(InstalledAddon, String)] = []
        for a in addons {
            if let imdb {
                let sid = StremioID.make(imdb: imdb, season: season, episode: episode)
                if a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)); continue }
            }
            let tid = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: season, episode: episode)
            if a.manifest.supportsStream(type: type, id: tid), a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                jobs.append((a, tid))
            }
        }
        guard !jobs.isEmpty else { return (false, false) }
        return await withTaskGroup(of: [AddonStream]?.self) { group -> (found: Bool, answered: Bool)? in
            for (addon, sid) in jobs {
                group.addTask { await QBLog.attempt("details", "client.streams", { try await client.streams(addon, type: type, id: sid, timeout: 10) }) }
            }
            var answered = false
            for await streams in group {
                if Task.isCancelled {
                    group.cancelAll()
                    return nil
                }
                guard let streams else { continue }
                answered = true
                if UHDMatcher.any(streams) {
                    group.cancelAll()
                    return (true, true)
                }
            }
            return Task.isCancelled ? nil : (false, answered)
        }
    }
}

enum DetailsMetrics {
    /// Poster width in the 3-column similar grid on a ~393pt phone.
    static let gridPoster: CGFloat = 113

    /// The header picture plan for a page of this width (shared by the page and the prefetch, so a warmed
    /// picture is exactly the one the page asks for).
    @MainActor
    static func headerPlan(_ path: String?, width w: CGFloat) -> RemoteImage.Plan {
        RemoteImage.plan(path: path, kind: .backdrop, width: w, height: (w * 1.05).rounded(), quality: .original(decodeScale: 1))
    }

    /// Width of the screen a card page fills.
    @MainActor
    static var pageWidth: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let w = scene?.screen.bounds.width ?? 0
        return w > 0 ? w : 393
    }
}

enum Format {
    /// Text from TMDB with Western digits 0-9 (Arabic bios and stories sometimes carry ٢٠٠٤ or ۲۰۰۴).
    static func digits(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { (0x0660...0x0669).contains($0.value) || (0x06F0...0x06F9).contains($0.value) }) else { return s }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x0660...0x0669: out.append(Unicode.Scalar(UInt8(u.value - 0x0660 + 48)))
            case 0x06F0...0x06F9: out.append(Unicode.Scalar(UInt8(u.value - 0x06F0 + 48)))
            default: out.append(u)
            }
        }
        return String(out)
    }

    /// "2 س 5 د" / "45 د"
    static func runtime(_ minutes: Int?) -> String? {
        guard let m = minutes, m > 0 else { return nil }
        if m < 60 { return L("%@ د", "\(m)") }
        return m % 60 == 0 ? L("%@ س", "\(m / 60)") : L("%@ س %@ د", "\(m / 60)", "\(m % 60)")
    }

    static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ s: String?) -> Date? { s.flatMap { ymd.date(from: $0) } }

    /// "12 ديسمبر" / "12 Dec" in the app language, Western digits.
    static func day(_ s: String?) -> String? {
        guard let d = date(s) else { return nil }
        return formatter("d MMM").string(from: d)
    }

    /// "4 أبريل 1965" / "4 April 1965": day, month name, year, Western digits.
    static func longDate(_ s: String?) -> String? {
        guard let d = date(s) else { return nil }
        return formatter("d MMMM y").string(from: d)
    }

    /// One formatter per pattern and app language, made once: these run inside episode cards while the strip
    /// scrolls, and making a DateFormatter there each time cost main-thread time on every new card.
    private static var formatters: [String: DateFormatter] = [:]
    private static let formattersLock = NSLock()
    private static func formatter(_ pattern: String) -> DateFormatter {
        let locale = L10n.language == .arabic ? "ar_SA@numbers=latn" : "en_US"
        let key = locale + "|" + pattern
        formattersLock.lock(); defer { formattersLock.unlock() }
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: locale)
        f.dateFormat = pattern
        formatters[key] = f
        return f
    }

    /// Simple series status.
    static func status(_ s: String?) -> String? {
        switch s ?? "" {
        case "Returning Series": L("مستمر")
        case "Ended": L("انتهى")
        case "Canceled": L("أُلغي")
        case "In Production": L("قيد الإنتاج")
        default: nil
        }
    }

    static func seasons(_ n: Int?) -> String? {
        guard let n, n > 0 else { return nil }
        return n == 1 ? L("موسم واحد") : L("%@ مواسم", "\(n)")
    }
}
