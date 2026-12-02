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
            case 0x0660...0x0669: out.append(Unicode.Scalar(u.value - 0x0660 + 48)!)
            case 0x06F0...0x06F9: out.append(Unicode.Scalar(u.value - 0x06F0 + 48)!)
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
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: L10n.language == .arabic ? "ar_SA@numbers=latn" : "en_US")
        f.dateFormat = "d MMM"
        return f.string(from: d)
    }

    /// "4 أبريل 1965" / "4 April 1965": day, month name, year, Western digits.
    static func longDate(_ s: String?) -> String? {
        guard let d = date(s) else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: L10n.language == .arabic ? "ar_SA@numbers=latn" : "en_US")
        f.dateFormat = "d MMMM y"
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
