import Foundation
import QBKit

/// QBB2-18 (TryBox hero): a title's awards line ("4 جوائز") from Cinemeta's meta (keyless, already used for the
/// IMDb rating), looked up once per title and kept for the session. Nothing shows when it has none.
@MainActor
final class AwardsStore: ObservableObject {
    static let shared = AwardsStore()
    /// title id → the line ("" = looked up, nothing to show).
    @Published private(set) var lines: [String: String] = [:]
    private var asked: Set<String> = []

    func line(_ item: MediaItem) -> String? {
        guard let s = lines[item.id], !s.isEmpty else { return nil }
        return s
    }

    func load(_ item: MediaItem, tmdb: TMDBClient) async {
        guard !asked.contains(item.id) else { return }
        asked.insert(item.id)
        guard let id = try? await tmdb.imdbID(item.kind, item.tmdbID), id.hasPrefix("tt"),
              let url = URL(string: "https://v3-cinemeta.strem.io/meta/\(item.kind == .movie ? "movie" : "series")/\(id).json")
        else { lines[item.id] = ""; return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = obj["meta"] as? [String: Any] else { asked.remove(item.id); return }
        lines[item.id] = AwardsLine.line(meta["awards"] as? String, arabic: L10n.language == .arabic) ?? ""
    }
}
