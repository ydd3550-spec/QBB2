import Foundation
import QBKit

/// How a row looks.
/// Each kind of row has its own card shape.
enum RowStyle {
    /// Portrait posters.
    case poster
    /// Landscape backdrop with title under it.
    case wide
    /// Big stroked numbers with overlapping posters.
    case top10
    /// Logo tiles.
    case platforms
    /// Tall posters (new releases).
    case bigPoster
    /// Wide backdrop with the title logo (or bold title) on it (trending).
    case logoWide
    /// Series backdrop with a badge.
    case seriesWide
    /// Tall poster with the release date badge (coming soon).
    case upcoming
    /// One large featured card, then small posters (because you liked).
    case featured
    /// Bold typographic genre tiles.
    case genreTiles
}

/// One Home row: a TMDB list and its look.
struct RowSpec: Identifiable, Hashable {
    let id: String
    let title: String
    let path: String
    let query: [String: String]
    let kind: MediaKind?
    let style: RowStyle
    /// Trending-style rows hide titles he already opened or saved (never below 8 cards).
    var hidesSeen: Bool = false

    var endpoint: Endpoint { Endpoint(path, query) }

    static func == (a: RowSpec, b: RowSpec) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Home (mixed overview) and one page per type, each with its own hero, its own Top 10 and only its type.
enum HomeFeed: String, CaseIterable, Identifiable {
    case all, movies, series, arabic, anime, korean, kids

    /// The pills, in order.
    static let pills: [HomeFeed] = [.movies, .series, .arabic, .anime, .korean, .kids]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: L("الرئيسية")
        case .movies: L("أفلام")
        case .series: L("مسلسلات")
        case .arabic: L("عربي")
        case .anime: L("أنمي")
        case .korean: L("كوري")
        case .kids: L("أطفال")
        }
    }

    /// The hero carousel source.
    var hero: (Endpoint, MediaKind?) {
        switch self {
        case .all: (Endpoint("trending/all/day"), nil)
        case .movies: (Endpoint("trending/movie/day"), .movie)
        case .series: (Endpoint("trending/tv/day"), .tv)
        case .arabic: (Endpoint("discover/tv", Q.arabicPopularTV), .tv)
        case .anime: (Endpoint("discover/tv", Q.anime), .tv)
        case .korean: (Endpoint("discover/tv", Q.lang("ko")), .tv)
        case .kids: (Endpoint("discover/movie", Q.kidsMovies), .movie)
        }
    }

    /// A fixed, logical order per view (never shuffled, never reordered between launches; only content refreshes):
    /// Top 10 → genres → new → trending → platforms → by-genre rows.
    var rows: [RowSpec] {
        switch self {
        case .all:
            // One Top 10; platforms once, lower down; every section a different purpose.
            [
                RowSpec(id: "top10", title: L("أفضل 10 اليوم"), path: "trending/all/day", query: [:], kind: nil, style: .top10),
                RowSpec(id: "now-playing", title: L("في السينما الآن"), path: "movie/now_playing", query: ["region": "SA"], kind: .movie, style: .bigPoster),
                RowSpec(id: "popular-tv", title: L("مسلسلات يتابعها الكل"), path: "tv/popular", query: [:], kind: .tv, style: .logoWide, hidesSeen: true),
                RowSpec(id: "platforms", title: L("تصفح حسب المنصة"), path: "", query: [:], kind: nil, style: .platforms),
                RowSpec(id: "ar-tv", title: L("مسلسلات عربية"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .seriesWide),
                RowSpec(id: "top-rated", title: L("الأعلى تقييمًا"), path: "movie/top_rated", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "upcoming", title: L("قريبًا"), path: "discover/movie", query: Q.upcoming, kind: .movie, style: .upcoming)
            ]
        case .movies:
            [
                RowSpec(id: "m-top10", title: L("أفضل 10 أفلام اليوم"), path: "trending/movie/day", query: [:], kind: .movie, style: .top10),
                RowSpec(id: "m-genres", title: L("تصنيفات الأفلام"), path: "", query: [:], kind: .movie, style: .genreTiles),
                RowSpec(id: "m-now", title: L("في السينما الآن"), path: "movie/now_playing", query: ["region": "SA"], kind: .movie, style: .bigPoster),
                RowSpec(id: "m-top", title: L("الأعلى تقييمًا"), path: "movie/top_rated", query: [:], kind: .movie, style: .poster),
                RowSpec(id: "m-ar", title: L("أفلام عربية"), path: "discover/movie", query: Q.arabicMovies, kind: .movie, style: .wide),
                RowSpec(id: "m-thriller", title: L("إثارة وتشويق"), path: "discover/movie", query: Q.genre(53), kind: .movie, style: .poster),
                RowSpec(id: "m-scifi", title: L("خيال علمي"), path: "discover/movie", query: Q.genre(878), kind: .movie, style: .poster),
                RowSpec(id: "m-animation", title: L("أفلام أنيميشن"), path: "discover/movie", query: Q.genre(16), kind: .movie, style: .wide),
                RowSpec(id: "m-indian", title: L("أفلام هندية"), path: "discover/movie", query: Q.lang("hi"), kind: .movie, style: .poster),
                RowSpec(id: "m-upcoming", title: L("قريبًا"), path: "discover/movie", query: Q.upcoming, kind: .movie, style: .upcoming)
            ]
        case .series:
            [
                RowSpec(id: "s-top10", title: L("أفضل 10 مسلسلات اليوم"), path: "trending/tv/day", query: [:], kind: .tv, style: .top10),
                RowSpec(id: "s-genres", title: L("تصنيفات المسلسلات"), path: "", query: [:], kind: .tv, style: .genreTiles),
                RowSpec(id: "s-air", title: L("تُعرض هذا الأسبوع"), path: "tv/on_the_air", query: [:], kind: .tv, style: .seriesWide),
                RowSpec(id: "s-top", title: L("الأعلى تقييمًا"), path: "tv/top_rated", query: [:], kind: .tv, style: .poster),
                RowSpec(id: "s-ar", title: L("مسلسلات عربية"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .bigPoster),
                RowSpec(id: "s-tr", title: L("مسلسلات تركية"), path: "discover/tv", query: Q.lang("tr"), kind: .tv, style: .poster),
                RowSpec(id: "s-kr", title: L("مسلسلات كورية"), path: "discover/tv", query: Q.lang("ko"), kind: .tv, style: .seriesWide),
                RowSpec(id: "s-crime", title: L("جريمة"), path: "discover/tv", query: Q.genre(80), kind: .tv, style: .poster),
                RowSpec(id: "s-anime", title: L("أنمي"), path: "discover/tv", query: Q.anime, kind: .tv, style: .wide),
                RowSpec(id: "s-docs", title: L("وثائقي"), path: "discover/tv", query: Q.genre(99), kind: .tv, style: .poster)
            ]
        case .arabic:
            [
                RowSpec(id: "a-top", title: L("أفضل 10 عربي"), path: "discover/tv", query: Q.arabicPopularTV, kind: .tv, style: .top10),
                RowSpec(id: "a-new", title: L("مسلسلات عربية جديدة"), path: "discover/tv", query: Q.arabicNewTV, kind: .tv, style: .seriesWide),
                RowSpec(id: "a-movies", title: L("أفلام عربية"), path: "discover/movie", query: Q.arabicMovies, kind: .movie, style: .poster),
                RowSpec(id: "a-gulf", title: L("خليجي"), path: "discover/tv", query: Q.country("SA|KW|AE|QA|BH|OM"), kind: .tv, style: .bigPoster),
                RowSpec(id: "a-eg", title: L("مصري"), path: "discover/tv", query: Q.country("EG"), kind: .tv, style: .poster),
                RowSpec(id: "a-sy", title: L("شامي"), path: "discover/tv", query: Q.country("SY|LB|JO"), kind: .tv, style: .wide),
                RowSpec(id: "a-rated", title: L("الأعلى تقييمًا عربيًا"), path: "discover/tv", query: Q.arabicTopRated, kind: .tv, style: .poster),
                RowSpec(id: "a-comedy", title: L("كوميدي عربي"), path: "discover/tv", query: Q.arabicGenre(35), kind: .tv, style: .poster),
                RowSpec(id: "a-movies-new", title: L("أحدث الأفلام العربية"), path: "discover/movie", query: Q.arabicNewMovies, kind: .movie, style: .wide)
            ]
        case .anime:
            [
                RowSpec(id: "an-top10", title: L("أفضل 10 أنمي"), path: "discover/tv", query: Q.anime, kind: .tv, style: .top10),
                RowSpec(id: "an-new", title: L("أنمي جديد"), path: "discover/tv", query: Q.animeNew, kind: .tv, style: .seriesWide),
                RowSpec(id: "an-rated", title: L("الأعلى تقييمًا في الأنمي"), path: "discover/tv", query: Q.animeTopRated, kind: .tv, style: .poster),
                RowSpec(id: "an-movies", title: L("أفلام أنمي"), path: "discover/movie", query: Q.animeMovies, kind: .movie, style: .bigPoster),
                RowSpec(id: "an-action", title: L("أنمي أكشن ومغامرة"), path: "discover/tv", query: Q.animeGenre(10759), kind: .tv, style: .poster),
                RowSpec(id: "an-fantasy", title: L("أنمي خيال"), path: "discover/tv", query: Q.animeGenre(10765), kind: .tv, style: .wide)
            ]
        case .korean:
            [
                RowSpec(id: "ko-top10", title: L("أفضل 10 كوري"), path: "discover/tv", query: Q.lang("ko"), kind: .tv, style: .top10),
                RowSpec(id: "ko-new", title: L("مسلسلات كورية جديدة"), path: "discover/tv", query: Q.newIn("ko"), kind: .tv, style: .seriesWide),
                RowSpec(id: "ko-rated", title: L("الأعلى تقييمًا كوريًا"), path: "discover/tv", query: Q.topRatedIn("ko"), kind: .tv, style: .poster),
                RowSpec(id: "ko-drama", title: L("دراما كورية"), path: "discover/tv", query: Q.langGenre("ko", 18), kind: .tv, style: .poster),
                RowSpec(id: "ko-crime", title: L("جريمة وغموض كوري"), path: "discover/tv", query: Q.langGenre("ko", 80), kind: .tv, style: .wide),
                RowSpec(id: "ko-movies", title: L("أفلام كورية"), path: "discover/movie", query: Q.lang("ko"), kind: .movie, style: .bigPoster)
            ]
        case .kids:
            [
                RowSpec(id: "k-top10", title: L("أفضل 10 للأطفال"), path: "discover/movie", query: Q.kidsMovies, kind: .movie, style: .top10),
                RowSpec(id: "k-tv", title: L("مسلسلات أطفال"), path: "discover/tv", query: Q.genre(10762), kind: .tv, style: .seriesWide),
                RowSpec(id: "k-animation", title: L("أفلام أنيميشن"), path: "discover/movie", query: Q.genre(16), kind: .movie, style: .bigPoster),
                RowSpec(id: "k-family", title: L("أفلام عائلية"), path: "discover/movie", query: Q.genre(10751), kind: .movie, style: .poster),
                RowSpec(id: "k-ar", title: L("كرتون عربي"), path: "discover/tv", query: Q.arabicGenre(16), kind: .tv, style: .poster)
            ]
        }
    }

    /// The kind "because you liked" draws from (nil = any).
    var seedKind: MediaKind? {
        switch self {
        case .movies: .movie
        case .series: .tv
        default: nil
        }
    }

    var allowsBecause: Bool { self == .all || self == .movies || self == .series }
    var allowsMoods: Bool { self == .all || self == .movies || self == .series }
    var moodKind: MediaKind { self == .series ? .tv : .movie }

    /// "لأن عجبك …": TMDB recommendations for the latest title he opened or saved.
    static func becauseRow(_ seed: MediaItem) -> RowSpec {
        RowSpec(id: "because", title: L("لأن عجبك %@", seed.title), path: "\(seed.kind.rawValue)/\(seed.tmdbID)/recommendations",
                query: [:], kind: seed.kind, style: .featured, hidesSeen: true)
    }

    static func moodRow(_ mood: Mood, kind: MediaKind) -> RowSpec {
        RowSpec(id: "mood-\(mood.rawValue)-\(kind.rawValue)", title: L("على مزاجك: %@", mood.title),
                path: "discover/\(kind.rawValue)", query: Q.genre(mood.genre(kind)), kind: kind, style: .wide)
    }
}

/// Mood chips on Home (one tap shows a row for that mood; اقتراحات لك follows the chosen mood).
enum Mood: String, CaseIterable, Identifiable {
    case laugh, horror, action, family, thriller, fantasy
    var id: String { rawValue }

    var title: String {
        switch self {
        case .laugh: L("كوميدي")
        case .horror: L("رعب")
        case .action: L("أكشن")
        case .family: L("عائلي")
        case .thriller: L("تشويق")
        case .fantasy: L("خيال")
        }
    }

    var icon: String {
        switch self {
        case .laugh: "face.smiling"
        case .horror: "moon.haze.fill"
        case .action: "bolt.fill"
        case .family: "figure.2.and.child.holdinghands"
        case .thriller: "flame.fill"
        case .fantasy: "sparkles"
        }
    }

    /// TMDB genre for movies or series (series have no horror genre: mystery stands in).
    func genre(_ kind: MediaKind) -> Int {
        switch (self, kind) {
        case (.laugh, _): 35
        case (.horror, .movie): 27
        case (.horror, .tv): 9648
        case (.action, .movie): 28
        case (.action, .tv): 10759
        case (.family, _): 10751
        case (.thriller, .movie): 53
        case (.thriller, .tv): 80
        case (.fantasy, .movie): 14
        case (.fantasy, .tv): 10765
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
    static let animeTopRated = ["with_genres": "16", "with_original_language": "ja", "sort_by": "vote_average.desc", "vote_count.gte": "200"]
    static let animeMovies = ["with_genres": "16", "with_original_language": "ja", "sort_by": "popularity.desc", "vote_count.gte": "20"]
    static func animeGenre(_ id: Int) -> [String: String] {
        ["with_genres": "16,\(id)", "with_original_language": "ja", "sort_by": "popularity.desc"]
    }
    static var animeNew: [String: String] {
        ["with_genres": "16", "with_original_language": "ja", "sort_by": "first_air_date.desc", "first_air_date.lte": today, "vote_count.gte": "5"]
    }
    static let kidsMovies = ["with_genres": "10751|16", "sort_by": "popularity.desc", "vote_count.gte": "50", "certification_country": "US", "certification.lte": "PG"]
    static func langGenre(_ code: String, _ id: Int) -> [String: String] {
        ["with_original_language": code, "with_genres": "\(id)", "sort_by": "popularity.desc", "vote_count.gte": "10"]
    }
    static func topRatedIn(_ code: String) -> [String: String] {
        ["with_original_language": code, "sort_by": "vote_average.desc", "vote_count.gte": "100"]
    }
    static func newIn(_ code: String) -> [String: String] {
        ["with_original_language": code, "sort_by": "first_air_date.desc", "first_air_date.lte": today, "vote_count.gte": "3"]
    }
    static func arabicGenre(_ id: Int) -> [String: String] {
        ["with_original_language": "ar", "with_genres": "\(id)", "sort_by": "popularity.desc"]
    }
    static var arabicNewTV: [String: String] {
        ["with_original_language": "ar", "sort_by": "first_air_date.desc", "first_air_date.lte": today, "vote_count.gte": "1"]
    }
    static var arabicNewMovies: [String: String] {
        ["with_original_language": "ar", "sort_by": "primary_release_date.desc", "primary_release_date.lte": today, "vote_count.gte": "2"]
    }
    /// Coming soon: films opening after today anywhere (popular first). The Saudi-only upcoming list had a single
    /// film some weeks, so the row showed one lonely poster.
    static var upcoming: [String: String] {
        ["primary_release_date.gte": tomorrow, "sort_by": "popularity.desc", "with_release_type": "2|3",
         "include_adult": "false"]
    }
    static var tomorrow: String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(86_400))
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
