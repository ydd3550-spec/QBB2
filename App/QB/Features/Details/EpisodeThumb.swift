import SwiftUI
import QBKit

/// QBB2-58: an episode's picture, never an empty box. In order: TMDB's still; the add-on's (Cinemeta) thumbnail for
/// that episode; one of the title's backdrops (a different one per episode number when the title has several); a
/// quiet film icon. Used by the episode rows and by the saved moments.
struct EpisodeThumb: View {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let stillPath: String?
    let backdrops: [String]
    let width: CGFloat
    let height: CGFloat
    @State private var addonThumb: URL?

    /// The title's wide pictures (backdrops), each once, in the gallery's order; the item's own backdrop when the
    /// gallery has none.
    static func backdrops(item: MediaItem, details: MediaDetails?) -> [String] {
        var out: [String] = []
        for g in details?.gallery ?? [] where g.aspect > 1.3 && !out.contains(g.path) {
            out.append(g.path)
        }
        if out.isEmpty, let b = item.backdropPath { out.append(b) }
        return out
    }

    private var backdrop: String? {
        guard !backdrops.isEmpty else { return nil }
        let i = max(0, (episode ?? 1) - 1) % backdrops.count
        return backdrops[i]
    }

    var body: some View {
        ZStack {
            Theme.placeholder
            if let stillPath {
                RemoteImage(path: stillPath, kind: .still, width: width, height: height, quality: .row)
            } else if let addonThumb {
                RemoteImage(url: addonThumb, width: width, height: height)
            } else if let b = backdrop {
                RemoteImage(path: b, kind: .backdrop, width: width, height: height)
            } else {
                Image(systemName: "film").font(.system(size: 18)).foregroundStyle(Theme.text3)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .task(id: "\(item.id)-\(season ?? -1)-\(episode ?? -1)-\(stillPath ?? "")") {
            guard stillPath == nil, let s = season, let e = episode else { return }
            if let u = await CinemetaMeta.load(item)?.thumb(season: s, episode: e), u != addonThumb {
                addonThumb = u
            }
        }
    }
}
