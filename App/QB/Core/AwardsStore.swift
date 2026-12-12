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
        guard let id = try? await tmdb.imdbID(item.kind, item.tmdbID),
              let url = CinemetaResponse.url(imdbID: id, movie: item.kind == .movie)
        else { lines[item.id] = ""; return }
        // Audit 6: typed Cinemeta answer through `HTTP`; a failure is logged and asked again next time.
        let meta: CinemetaResponse.Meta
        do {
            guard let m = try await HTTP.decode(CinemetaResponse.self, HTTP.get(url, timeout: 8)).meta else {
                asked.remove(item.id)
                return
            }
            meta = m
        } catch {
            QBLog.failure("awards", "meta for \(id)", error)
            asked.remove(item.id)
            return
        }
        lines[item.id] = AwardsLine.line(meta.awards, arabic: L10n.language == .arabic) ?? ""
    }
}
