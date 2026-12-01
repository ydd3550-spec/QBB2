import SwiftUI
import QBKit

/// Details data: cached copy first (instant), then a refresh. Episodes load per season.
@MainActor
final class DetailsModel: ObservableObject {
    @Published private(set) var details: MediaDetails?
    @Published private(set) var error: String?
    @Published var season: Int?
    @Published private(set) var episodes: [Int: [Episode]] = [:]
    @Published private(set) var episodesError: [Int: String] = [:]

    let item: MediaItem
    private let tmdb: TMDBClient

    init(item: MediaItem, tmdb: TMDBClient) {
        self.item = item
        self.tmdb = tmdb
        if let cached = tmdb.cachedDetails(item.kind, item.tmdbID) {
            details = cached
            season = cached.seasons.first?.number
            if let s = season, let eps = tmdb.cachedEpisodes(item.tmdbID, s) { episodes[s] = eps }
        }
    }

    func load() async {
        do {
            let d = try await tmdb.details(item.kind, item.tmdbID, maxAge: Services.Age.details)
            if d != details { withAnimation(Motion.fade) { details = d } }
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

    /// Warm the first similar posters (they are a likely next tap).
    private func prefetchSimilar(_ d: MediaDetails) {
        let w = DetailsMetrics.gridPoster
        let urls = d.similar.prefix(6).compactMap { TMDBImage.url($0.posterPath, .poster, pixelWidth: Screen.pixels(w)) }
        ImagePipeline.shared.prefetch(urls, pixel: Screen.pixels(w * 1.5))
    }
}

enum DetailsMetrics {
    /// Poster width in the 3-column similar grid on a ~393pt phone.
    static let gridPoster: CGFloat = 113
}

enum Format {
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
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: L10n.language == .arabic ? "ar_SA@numbers=latn" : "en_US")
        f.dateFormat = "d MMM"
        return f.string(from: d)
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
