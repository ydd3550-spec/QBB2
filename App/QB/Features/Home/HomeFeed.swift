import Foundation
import QBKit

/// How a row looks.
enum RowStyle {
    case poster, wide, top10, platforms, bigPoster
}

/// One Home row: a TMDB list and its look.
struct RowSpec: Identifiable, Hashable {
    let id: String
    let title: String
    let path: String
    let query: [String: String]
    let kind: MediaKind?
    let style: RowStyle

    var endpoint: Endpoint { Endpoint(path, query) }

    static func == (a: RowSpec, b: RowSpec) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// The four Home feeds: everything, movies, series, Arabic.
enum HomeFeed: String, CaseIterable, Identifiable {
    case all, movies, series, arabic
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: L("الرئيسية")
        case .movies: L("أفلام")
        case .series: L("مسلسلات")
        case .arabic: L("عربي")
        }
    }

    /// The hero carousel source.
    var hero: (Endpoint, MediaKind?) {
        switch self {
        case .all: (Endpoint("trending/all/day"), nil)
        case .movies: (Endpoint("trending/movie/day"), .movie)
        case .series: (Endpoint("trending/tv/day"), .tv)
        case .arabic: (Endpoint("discover/tv", Q.arabicPopularTV), .tv)
        }
    }

    var rows: [RowSpec] {
        switch self {
        case .all:
            [
                RowSpec(id: "top10", title: L("أفضل 10 اليوم"), path: "trending/all/day", query: [:], kind: nil, style: .top10),
                RowSpec(id: "platforms", title: L("المنصات"), path: "", query: [:], kind: nil, style: .platforms),
                RowSpec(id: "trend-movies", title: L("أفلام رائجة هذا الأسبوع"), path: "trending/movie/week", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "trend-tv", title: L("مسلسلات رائجة هذا الأسبوع"), path: "trending/tv/week", query: [:], kind: .tv, style: .poster),
                RowSpec(id: "ar-tv", title: L("مسلسلات عربية"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .wide),
                RowSpec(id: "ar-movies", title: L("أفلام عربية"), path: "discover/movie", query: Q.arabicMovies, kind: .movie, style: .poster),
                RowSpec(id: "now-playing", title: L("في السينما الآن"), path: "movie/now_playing", query: ["region": "SA"], kind: .movie, style: .bigPoster),
                RowSpec(id: "top-rated", title: L("الأعلى تقييمًا"), path: "movie/top_rated", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "kr-tv", title: L("مسلسلات كورية"), path: "discover/tv", query: Q.lang("ko"), kind: .tv, style: .poster),
                RowSpec(id: "tr-tv", title: L("مسلسلات تركية"), path: "discover/tv", query: Q.lang("tr"), kind: .tv, style: .wide),
                RowSpec(id: "anime", title: L("أنمي"), path: "discover/tv", query: Q.anime, kind: .tv, style: .poster),
                RowSpec(id: "upcoming", title: L("قريبًا"), path: "movie/upcoming", query: ["region": "SA"], kind: .movie, style: .wide)
            ]
        case .movies:
            [
                RowSpec(id: "m-top10", title: L("أفضل 10 أفلام اليوم"), path: "trending/movie/day", query: [:], kind: .movie, style: .top10),
                RowSpec(id: "m-popular", title: L("الأكثر مشاهدة"), path: "movie/popular", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "m-now", title: L("في السينما الآن"), path: "movie/now_playing", query: ["region": "SA"], kind: .movie, style: .bigPoster),
                RowSpec(id: "m-action", title: L("أكشن"), path: "discover/movie", query: Q.genre(28), kind: .movie, style: .wide),
                RowSpec(id: "m-top", title: L("الأعلى تقييمًا"), path: "movie/top_rated", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "m-comedy", title: L("كوميديا"), path: "discover/movie", query: Q.genre(35), kind: .movie, style: .poster),
                RowSpec(id: "m-ar", title: L("أفلام عربية"), path: "discover/movie", query: Q.arabicMovies, kind: .movie, style: .wide),
                RowSpec(id: "m-thriller", title: L("إثارة وتشويق"), path: "discover/movie", query: Q.genre(53), kind: .movie, style: .poster),
                RowSpec(id: "m-scifi", title: L("خيال علمي"), path: "discover/movie", query: Q.genre(878), kind: .movie, style: .poster),
                RowSpec(id: "m-horror", title: L("رعب"), path: "discover/movie", query: Q.genre(27), kind: .movie, style: .poster),
                RowSpec(id: "m-animation", title: L("أفلام أنيميشن"), path: "discover/movie", query: Q.genre(16), kind: .movie, style: .wide),
                RowSpec(id: "m-family", title: L("عائلي"), path: "discover/movie", query: Q.genre(10751), kind: .movie, style: .poster),
                RowSpec(id: "m-indian", title: L("أفلام هندية"), path: "discover/movie", query: Q.lang("hi"), kind: .movie, style: .poster),
                RowSpec(id: "m-upcoming", title: L("قريبًا"), path: "movie/upcoming", query: ["region": "SA"], kind: .movie, style: .wide)
            ]
        case .series:
            [
                RowSpec(id: "s-top10", title: L("أفضل 10 مسلسلات اليوم"), path: "trending/tv/day", query: [:], kind: .tv, style: .top10),
                RowSpec(id: "s-popular", title: L("الأكثر مشاهدة"), path: "tv/popular", query: [:], kind: .tv, style: .poster),
                RowSpec(id: "s-air", title: L("تُعرض هذا الأسبوع"), path: "tv/on_the_air", query: [:], kind: .tv, style: .wide),
                RowSpec(id: "s-top", title: L("الأعلى تقييمًا"), path: "tv/top_rated", query: [:], kind: .tv, style: .poster),
                RowSpec(id: "s-ar", title: L("مسلسلات عربية"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .bigPoster),
                RowSpec(id: "s-tr", title: L("مسلسلات تركية"), path: "discover/tv", query: Q.lang("tr"), kind: .tv, style: .poster),
                RowSpec(id: "s-kr", title: L("مسلسلات كورية"), path: "discover/tv", query: Q.lang("ko"), kind: .tv, style: .wide),
                RowSpec(id: "s-crime", title: L("جريمة"), path: "discover/tv", query: Q.genre(80), kind: .tv, style: .poster),
                RowSpec(id: "s-drama", title: L("دراما"), path: "discover/tv", query: Q.genre(18), kind: .tv, style: .poster),
                RowSpec(id: "s-anime", title: L("أنمي"), path: "discover/tv", query: Q.anime, kind: .tv, style: .wide),
                RowSpec(id: "s-scifi", title: L("خيال علمي وفانتازيا"), path: "discover/tv", query: Q.genre(10765), kind: .tv, style: .poster),
                RowSpec(id: "s-docs", title: L("وثائقي"), path: "discover/tv", query: Q.genre(99), kind: .tv, style: .poster)
            ]
        case .arabic:
            [
                RowSpec(id: "a-top", title: L("الأكثر رواجًا عربيًا"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .top10),
                RowSpec(id: "a-new", title: L("مسلسلات عربية جديدة"), path: "discover/tv", query: Q.arabicNewTV, kind: .tv, style: .wide),
                RowSpec(id: "a-movies", title: L("أفلام عربية"), path: "discover/movie", query: Q.arabicMovies, kind: .movie, style: .poster),
                RowSpec(id: "a-gulf", title: L("خليجي"), path: "discover/tv", query: Q.country("SA|KW|AE|QA|BH|OM"), kind: .tv, style: .bigPoster),
                RowSpec(id: "a-eg", title: L("مصري"), path: "discover/tv", query: Q.country("EG"), kind: .tv, style: .poster),
                RowSpec(id: "a-sy", title: L("شامي"), path: "discover/tv", query: Q.country("SY|LB|JO"), kind: .tv, style: .wide),
                RowSpec(id: "a-rated", title: L("الأعلى تقييمًا عربيًا"), path: "discover/tv", query: Q.arabicTopRated, kind: .tv, style: .poster),
                RowSpec(id: "a-comedy", title: L("كوميديا عربية"), path: "discover/tv", query: Q.arabicGenre(35), kind: .tv, style: .poster),
                RowSpec(id: "a-movies-new", title: L("أحدث الأفلام العربية"), path: "discover/movie", query: Q.arabicNewMovies, kind: .movie, style: .wide)
            ]
        }
    }
}

/// TMDB discover queries.
enum Q {
    static func lang(_ code: String) -> [String: String] {
        ["with_original_language": code, "sort_by": "popularity.desc", "vote_count.gte": "20"]
    }
    static func genre(_ id: Int) -> [String: String] {
        ["with_genres": "\(id)", "sort_by": "popularity.desc", "vote_count.gte": "50"]
    }
    static func country(_ codes: String) -> [String: String] {
        ["with_origin_country": codes, "with_original_language": "ar", "sort_by": "popularity.desc"]
    }
    static let arabicPopularTV = ["with_original_language": "ar", "sort_by": "popularity.desc"]
    static let arabicMovies = ["with_original_language": "ar", "sort_by": "popularity.desc", "vote_count.gte": "5"]
    static let arabicTopRated = ["with_original_language": "ar", "sort_by": "vote_average.desc", "vote_count.gte": "30"]
    static let anime = ["with_genres": "16", "with_original_language": "ja", "sort_by": "popularity.desc"]
    static func arabicGenre(_ id: Int) -> [String: String] {
        ["with_original_language": "ar", "with_genres": "\(id)", "sort_by": "popularity.desc"]
    }
    static var arabicNewTV: [String: String] {
        ["with_original_language": "ar", "sort_by": "first_air_date.desc", "first_air_date.lte": today, "vote_count.gte": "1"]
    }
    static var arabicNewMovies: [String: String] {
        ["with_original_language": "ar", "sort_by": "primary_release_date.desc", "primary_release_date.lte": today, "vote_count.gte": "2"]
    }
    /// Day-stable value so the cache key changes only once a day.
    static var today: String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}
