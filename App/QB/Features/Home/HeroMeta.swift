import Foundation

/// Mix hero meta line (design/styles/mix/home.png): "فيلم · 2026 · مغامرة، حركة" - the kind first, then the year,
/// then at most two genres in one part. Pure, so it is unit tested.
enum HeroMeta {
    /// At most this many genres are shown.
    static let maxGenres = 2

    static func parts(kind: String, year: String?, genres: [String]) -> [String] {
        var out: [String] = [kind]
        if let year, !year.isEmpty { out.append(year) }
        let names = genres.filter { !$0.isEmpty }.prefix(maxGenres)
        if !names.isEmpty { out.append(names.joined(separator: "، ")) }
        return out
    }
}
