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

    /// Rating with one decimal, nil when there are too few votes to mean anything.
    public var ratingText: String? {
        guard rating > 0, voteCount >= 5 else { return nil }
        return String(format: "%.1f", rating)
    }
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
