import Foundation

/// Raw TMDB JSON shapes. Every field is optional so one odd item never breaks a whole list.
struct RawPage: Decodable {
    let page: Int?
    let total_pages: Int?
    let results: [RawItem]?
}

struct RawItem: Decodable {
    let id: Int?
    let media_type: String?
    let title: String?
    let name: String?
    let original_title: String?
    let original_name: String?
    let overview: String?
    let poster_path: String?
    let backdrop_path: String?
    let release_date: String?
    let first_air_date: String?
    let vote_average: Double?
    let vote_count: Int?
    let genre_ids: [Int]?
    let original_language: String?
    let profile_path: String?
    let known_for: [RawItem]?
    let known_for_department: String?
    let popularity: Double?
    let character: String?

    /// `fallbackKind` is used when the list has no media_type (movie/… and tv/… lists).
    func item(fallbackKind: MediaKind?) -> MediaItem? {
        guard let id else { return nil }
        let kind: MediaKind
        if let t = media_type {
            guard let k = MediaKind(rawValue: t) else { return nil } // person, collection…
            kind = k
        } else if let fallbackKind {
            kind = fallbackKind
        } else {
            kind = (title != nil || release_date != nil) ? .movie : .tv
        }
        let shown = (kind == .movie ? (title ?? name) : (name ?? title)) ?? ""
        let original = (kind == .movie ? original_title : original_name) ?? shown
        guard !shown.isEmpty else { return nil }
        let date = kind == .movie ? release_date : first_air_date
        return MediaItem(tmdbID: id, kind: kind, title: shown, originalTitle: original,
                         overview: (overview ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                         posterPath: poster_path.nonEmpty, backdropPath: backdrop_path.nonEmpty,
                         date: date.nonEmpty, rating: vote_average ?? 0, voteCount: vote_count ?? 0,
                         genreIDs: genre_ids ?? [], originalLanguage: original_language)
    }
}

struct RawGenreList: Decodable {
    let genres: [RawGenre]?
}
struct RawGenre: Decodable {
    let id: Int?
    let name: String?
}

struct RawDetails: Decodable {
    let id: Int?
    let title: String?
    let name: String?
    let original_title: String?
    let original_name: String?
    let overview: String?
    let tagline: String?
    let poster_path: String?
    let backdrop_path: String?
    let release_date: String?
    let first_air_date: String?
    let vote_average: Double?
    let vote_count: Int?
    let original_language: String?
    let genres: [RawGenre]?
    let runtime: Int?
    let episode_run_time: [Int]?
    let number_of_seasons: Int?
    let number_of_episodes: Int?
    let status: String?
    let seasons: [RawSeasonSummary]?
    let created_by: [RawPerson]?
    let credits: RawCredits?
    let recommendations: RawPage?
    let similar: RawPage?
    let videos: RawVideos?
    let images: RawImages?
    let translations: RawTranslations?
    let release_dates: RawReleaseDates?
    let content_ratings: RawContentRatings?
}

struct RawReleaseDates: Decodable {
    let results: [RawReleaseCountry]?
}
struct RawReleaseCountry: Decodable {
    let iso_3166_1: String?
    let release_dates: [RawReleaseDate]?
}
struct RawReleaseDate: Decodable {
    let certification: String?
    /// 1 premiere, 2 limited theatrical, 3 theatrical, 4 digital, 5 physical, 6 TV.
    var type: Int? = nil
    var release_date: String? = nil
}
struct RawContentRatings: Decodable {
    let results: [RawContentRating]?
}
struct RawContentRating: Decodable {
    let iso_3166_1: String?
    let rating: String?
}

struct RawPersonDetails: Decodable {
    let id: Int?
    let name: String?
    let biography: String?
    let profile_path: String?
    let birthday: String?
    let place_of_birth: String?
    let known_for_department: String?
    let combined_credits: RawCombinedCredits?
    let translations: RawTranslations?
    let images: RawPersonImages?
}
struct RawCombinedCredits: Decodable {
    let cast: [RawItem]?
    let crew: [RawItem]?
}
struct RawPersonImages: Decodable {
    let profiles: [RawImage]?
}

struct RawSeasonSummary: Decodable {
    let season_number: Int?
    let name: String?
    let episode_count: Int?
    let poster_path: String?
    let air_date: String?
}
struct RawPerson: Decodable {
    let id: Int?
    let name: String?
    let character: String?
    let job: String?
    let profile_path: String?
}
struct RawCredits: Decodable {
    let cast: [RawPerson]?
    let crew: [RawPerson]?
}
struct RawVideos: Decodable {
    let results: [RawVideo]?
}
struct RawVideo: Decodable {
    let key: String?
    let site: String?
    let type: String?
    let official: Bool?
    let iso_639_1: String?
    let size: Int?
}
struct RawImages: Decodable {
    let logos: [RawImage]?
    let posters: [RawImage]?
    let backdrops: [RawImage]?
}
struct RawImage: Decodable {
    let file_path: String?
    let iso_639_1: String?
    let vote_average: Double?
    let width: Int?
    let height: Int?
}
struct RawTranslations: Decodable {
    let translations: [RawTranslation]?
}
struct RawTranslation: Decodable {
    let iso_639_1: String?
    let iso_3166_1: String?
    let data: RawTranslationData?
}
struct RawTranslationData: Decodable {
    let title: String?
    let name: String?
    let overview: String?
    let biography: String?
}

struct RawSeason: Decodable {
    let episodes: [RawEpisode]?
}
struct RawEpisode: Decodable {
    let id: Int?
    let season_number: Int?
    let episode_number: Int?
    let name: String?
    let overview: String?
    let still_path: String?
    let runtime: Int?
    let air_date: String?
}

struct RawProviders: Decodable {
    let results: [RawProvider]?
}
struct RawProvider: Decodable {
    let provider_id: Int?
    let provider_name: String?
    let logo_path: String?
    let display_priority: Int?
    let display_priorities: [String: Int]?
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
