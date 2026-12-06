import Foundation

/// The "by country" sections shown with the genres, in tile order: Arabic, Turkish, Korean, Asian, Indian, each with
/// films and series.
/// TMDB has no "country of the work" filter, so a section is the title's own (original) language.
public enum RegionCatalog: String, CaseIterable, Codable, Hashable, Sendable {
    case arabic, turkish, korean, asian, indian

    /// ISO 639-1 original languages. Asian: Japanese, Mandarin, Cantonese (TMDB "cn"), Thai. Korean has its own section.
    public var languages: [String] {
        switch self {
        case .arabic: ["ar"]
        case .turkish: ["tr"]
        case .korean: ["ko"]
        case .asian: ["ja", "zh", "cn", "th"]
        case .indian: ["hi"]
        }
    }

    /// Arabic name (the app shows it through its localization table).
    public var arabicName: String {
        switch self {
        case .arabic: "عربي"
        case .turkish: "تركي"
        case .korean: "كوري"
        case .asian: "آسيوي"
        case .indian: "هندي"
        }
    }

    /// The side a tile opens on when it has no kind of its own (the التصنيفات panel): series for Arabic, Turkish
    /// and Korean, which are known mostly for their series; films for Asian and Indian.
    public var defaultKind: MediaKind {
        switch self {
        case .arabic, .turkish, .korean: .tv
        case .asian, .indian: .movie
        }
    }

    /// Genres left out. Asian: animation (16), so anime does not fill the section. Series everywhere: talk (10767),
    /// reality (10764) and news (10763) shows, which crowd out drama in Korean and Turkish popularity lists.
    public func excludedGenres(_ kind: MediaKind) -> [Int] {
        var g: [Int] = self == .asian ? [16] : []
        if kind == .tv { g += [10763, 10764, 10767] }
        return g
    }

    /// Fewest votes a title needs. The pages show every title TMDB has in the language (he wants all of them), so
    /// this only drops empty entries nobody ever rated, the same for films and series.
    public func minVotes(_ kind: MediaKind) -> Int { 1 }

    /// TMDB's discover answers at most 500 pages (20 titles each, 10,000 per list).
    public static let maxPages = 500

    /// discover query for one page. `today` ("yyyy-MM-dd") keeps unreleased titles out of the newest-first order.
    public func query(_ kind: MediaKind, page: Int, sort: RegionSort = .popular, today: String? = nil) -> [String: String] {
        var q = ["with_original_language": languages.joined(separator: "|"),
                 "sort_by": sort.sortBy(kind),
                 "vote_count.gte": "\(minVotes(kind))",
                 "include_adult": "false",
                 "page": "\(min(max(page, 1), Self.maxPages))"]
        let ex = excludedGenres(kind)
        if !ex.isEmpty { q["without_genres"] = ex.map(String.init).joined(separator: ",") }
        if sort == .newest, let today, !today.isEmpty {
            q[kind == .movie ? "primary_release_date.lte" : "first_air_date.lte"] = today
        }
        return q
    }

    public func endpoint(_ kind: MediaKind, page: Int, sort: RegionSort = .popular, today: String? = nil) -> Endpoint {
        Endpoint("discover/\(kind.rawValue)", query(kind, page: page, sort: sort, today: today))
    }

    /// Pages a list really has: what TMDB says, never past its 500-page limit.
    public static func pageLimit(_ totalPages: Int) -> Int { min(max(totalPages, 0), maxPages) }

    /// A title belongs on the page: right kind, has a poster, in one of the section's languages (a second check on
    /// TMDB's filter), and not animation in the Asian section.
    public func accepts(_ item: MediaItem, kind: MediaKind) -> Bool {
        guard item.kind == kind, let p = item.posterPath, !p.isEmpty else { return false }
        guard let lang = item.originalLanguage?.lowercased(), languages.contains(lang) else { return false }
        let ex = Set(excludedGenres(kind))
        return !item.genreIDs.contains(where: ex.contains)
    }

    /// The titles of a new page that may be added: accepted and not already on the screen (each title once).
    /// `seen` is updated with what was taken.
    public func fresh(_ page: [MediaItem], kind: MediaKind, seen: inout Set<String>) -> [MediaItem] {
        page.filter { accepts($0, kind: kind) && seen.insert($0.id).inserted }
    }

    /// The tile picture: the first title with a wide backdrop that no other tile already uses.
    public static func pickBackdrop(_ items: [MediaItem], taken: Set<String>) -> String? {
        items.lazy.compactMap(\.backdropPath).first { !$0.isEmpty && !taken.contains($0) }
    }
}

/// Order of a section page: most popular first, or newest release first.
public enum RegionSort: String, CaseIterable, Codable, Hashable, Sendable {
    case popular, newest

    public func sortBy(_ kind: MediaKind) -> String {
        switch self {
        case .popular: "popularity.desc"
        case .newest: kind == .movie ? "primary_release_date.desc" : "first_air_date.desc"
        }
    }
}
