import Foundation

public enum MediaKind: String, Codable, Hashable, Sendable {
    case movie, tv
}

/// One title as shown on cards (from any TMDB list).
public struct MediaItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(kind.rawValue)-\(tmdbID)" }
    public let tmdbID: Int
    public let kind: MediaKind
    public let title: String
    public let originalTitle: String
    public let overview: String
    public let posterPath: String?
    public let backdropPath: String?
    public let date: String?
    public let rating: Double
    public let voteCount: Int
    public let genreIDs: [Int]
    public let originalLanguage: String?

    public init(tmdbID: Int, kind: MediaKind, title: String, originalTitle: String = "", overview: String = "",
                posterPath: String? = nil, backdropPath: String? = nil, date: String? = nil, rating: Double = 0,
                voteCount: Int = 0, genreIDs: [Int] = [], originalLanguage: String? = nil) {
        self.tmdbID = tmdbID; self.kind = kind; self.title = title; self.originalTitle = originalTitle
        self.overview = overview; self.posterPath = posterPath; self.backdropPath = backdropPath; self.date = date
        self.rating = rating; self.voteCount = voteCount; self.genreIDs = genreIDs; self.originalLanguage = originalLanguage
    }

    /// "2024" from "2024-05-01"
    public var year: String? {
        guard let date, date.count >= 4 else { return nil }
        return String(date.prefix(4))
    }

    /// The score shown everywhere for this title: one value per title for the whole session (the title page's own
    /// figure once it has been read, otherwise the first one seen), so a list never says 6.8 where another says 6.9.
    public var shownRating: Double { RatingBook.shared.rating(for: self) }

    /// Rating with one decimal, nil when there are too few votes to mean anything.
    public var ratingText: String? {
        guard voteCount >= 5 else { return nil }
        return RatingFormat.text(shownRating)
    }

    /// The same title under another name (English title filled in for a list).
    public func renamed(_ newTitle: String) -> MediaItem {
        MediaItem(tmdbID: tmdbID, kind: kind, title: newTitle, originalTitle: originalTitle, overview: overview,
                  posterPath: posterPath, backdropPath: backdropPath, date: date, rating: rating, voteCount: voteCount,
                  genreIDs: genreIDs, originalLanguage: originalLanguage)
    }
}

/// The one rating formatter: one decimal, Western digits, nil for no score.
public enum RatingFormat {
    public static func text(_ rating: Double) -> String? {
        guard rating > 0 else { return nil }
        // Rounded once, half away from zero, so 6.85 is 6.9 on every screen.
        let r = (rating * 10).rounded(.toNearestOrAwayFromZero) / 10
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), r)
    }
}

/// One rating per title for the session.
public final class RatingBook: @unchecked Sendable {
    public static let shared = RatingBook()
    private let lock = NSLock()
    private var values: [String: (rating: Double, fromDetails: Bool)] = [:]

    public init() {}

    public func record(_ item: MediaItem, fromDetails: Bool) {
        guard item.rating > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        if let old = values[item.id], old.fromDetails || !fromDetails, !(fromDetails && old.fromDetails) { return }
        values[item.id] = (item.rating, fromDetails)
    }

    public func rating(for item: MediaItem) -> Double {
        lock.lock()
        let known = values[item.id]
        lock.unlock()
        if let known { return known.rating }
        record(item, fromDetails: false)
        return item.rating
    }

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        values = [:]
    }
}

/// Genre names as the app says them.
public enum GenreName {
    public static func display(_ name: String) -> String {
        switch name.trimmingCharacters(in: .whitespaces) {
        case "كوميديا": return "كوميدي"
        default: return name
        }
    }

    /// QBB2-45: TMDB's Arabic list sometimes comes back in English (Thriller, Adventure); the app's own Arabic names.
    public static let arabic: [Int: String] = [
        28: "أكشن", 12: "مغامرة", 16: "أنمي", 35: "كوميدي", 80: "جريمة", 99: "وثائقي", 18: "دراما",
        10751: "عائلي", 14: "خيال", 36: "تاريخي", 27: "رعب", 10402: "موسيقى", 9648: "غموض",
        10749: "رومانسي", 878: "خيال علمي", 10770: "فيلم تلفزيوني", 53: "تشويق", 10752: "حرب", 37: "غربي",
        10759: "أكشن ومغامرة", 10762: "أطفال", 10763: "أخبار", 10764: "واقعي", 10765: "خيال علمي",
        10766: "مسلسل طويل", 10767: "حواري", 10768: "حرب وسياسة",
    ]
}

public struct CastMember: Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let role: String
    public let profilePath: String?
}

public struct SeasonSummary: Hashable, Sendable, Identifiable {
    public var id: Int { number }
    public let number: Int
    public let name: String
    public let episodeCount: Int
    public let posterPath: String?
    public let airDate: String?
}

public struct Episode: Hashable, Sendable, Identifiable {
    public let id: Int
    public let season: Int
    public let number: Int
    public let name: String
    public let overview: String
    public let stillPath: String?
    public let runtime: Int?
    public let airDate: String?
}

public struct Platform: Hashable, Sendable, Identifiable, Codable {
    public let id: Int
    public let name: String
    public let logoPath: String?
    public let priority: Int
}

public struct Genre: Hashable, Sendable, Identifiable, Codable {
    public let id: Int
    public let name: String
}

/// Full page data for one title.
public struct MediaDetails: Hashable, Sendable {
    public let item: MediaItem
    /// Best story for the app language (see TextPicker); `overviewLanguage` tells the layout direction.
    public let overview: String
    public let overviewLanguage: String
    public let tagline: String
    public let genres: [String]
    public let runtime: Int?
    public let seasonCount: Int?
    public let episodeCount: Int?
    public let seasons: [SeasonSummary]
    public let cast: [CastMember]
    public let directors: [String]
    public let similar: [MediaItem]
    public let trailerKey: String?
    public let logoPath: String?
    public let status: String?
    /// Best trailer (YouTube, official, app language first, highest resolution).
    public let trailer: Trailer?
    /// Age rating for the region (SA, then US), e.g. "PG-13" or "+15".
    public let certification: String?
    /// Photos for the gallery: backdrops without text first, then the rest.
    public let gallery: [GalleryImage]
    /// Every logo art (app language first).
    public let logos: [GalleryImage]
    /// Films: the cinema date he would see, as on the website: the Saudi theatrical date, else the US one, else
    /// TMDB's main release date ("yyyy-MM-dd").
    public var cinemaDate: String? = nil
    /// Every YouTube trailer key, best first (the trailer window falls back to the next one when YouTube refuses one).
    public var trailerKeys: [String] = []
}

public struct Trailer: Hashable, Sendable {
    public let key: String
    public let language: String?
    /// Vertical resolution TMDB reports (2160, 1080, 720...).
    public let size: Int?
    public let official: Bool
    public let type: String
    public init(key: String, language: String?, size: Int?, official: Bool, type: String) {
        self.key = key; self.language = language; self.size = size; self.official = official; self.type = type
    }
}

public struct GalleryImage: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let width: Int
    public let height: Int
    public let language: String?
    public var aspect: Double { height > 0 ? Double(width) / Double(height) : 16.0 / 9.0 }
    public init(path: String, width: Int, height: Int, language: String?) {
        self.path = path; self.width = width; self.height = height; self.language = language
    }
}

/// A person found by search.
public struct PersonHit: Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let profilePath: String?
    public let department: String?
    public let popularity: Double
    public let knownFor: [MediaItem]
}

/// The person page.
public struct PersonDetails: Hashable, Sendable {
    public let id: Int
    public let name: String
    public let biography: String
    public let biographyLanguage: String
    public let profilePath: String?
    public let birthday: String?
    public let placeOfBirth: String?
    public let department: String?
    /// Their titles, most known first.
    public let credits: [MediaItem]
    public let photos: [GalleryImage]
}

/// Hero artwork: logo title art and a poster without text (for full-bleed portrait heroes).
public struct HeroArt: Hashable, Sendable {
    public let logoPath: String?
    public let textlessPosterPath: String?
    public init(logoPath: String?, textlessPosterPath: String?) {
        self.logoPath = logoPath; self.textlessPosterPath = textlessPosterPath
    }
}

extension PersonHit {
    /// Audit 10: actors from every answer, each once, in the order the answers come (moved from SearchView).
    public static func unique(_ lists: [[PersonHit]]) -> [PersonHit] {
        var seen = Set<Int>()
        var out: [PersonHit] = []
        for list in lists {
            for p in list where seen.insert(p.id).inserted { out.append(p) }
        }
        return out
    }
}
