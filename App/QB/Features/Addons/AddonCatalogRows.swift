import SwiftUI
import QBKit

/// Home rows from the catalog add-ons he added (Cinemeta's Popular and the like), after the app's own rows, in the
/// order he added them. A title opens its page when the add-on names it by IMDb id (most do).
struct AddonCatalogRows: View {
    @ObservedObject var store: AddonsStore

    var body: some View {
        let rows = store.catalogRows
        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
            AddonCatalogRow(addon: r.addon, catalog: r.catalog, index: i)
                .id(AddonCatalogCache.key(r.addon, r.catalog) + "#\(AddonCatalogCache.generation)")
        }
    }
}

/// Catalog lists read this session (Home is rebuilt often; the list is asked for once).
@MainActor
enum AddonCatalogCache {
    static var lists: [String: [AddonMeta]] = [:]
    /// QBB2-16: lists saved before the last "حدّث الإضافات" are asked again; the rows are made again.
    static var refreshedAt: Date?
    static var generation = 0
    static func key(_ a: InstalledAddon, _ c: AddonCatalog) -> String { "\(a.manifestURL.absoluteString)|\(c.type)|\(c.id)" }
}

private struct AddonCatalogRow: View {
    let addon: InstalledAddon
    let catalog: AddonCatalog
    let index: Int
    @EnvironmentObject private var app: AppState
    @Environment(\.present) private var present
    @State private var metas: [AddonMeta]?
    @State private var opening: String?
    /// QBB2-16: a title of the add-on's own (no IMDb id) opened in its own sheet.
    @State private var ownTitle: AddonMeta?

    private static let cardW: CGFloat = 120

    var body: some View {
        Group {
            if let metas, metas.isEmpty {
                // Nothing to show: no row and no gap.
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: Theme.headerGap) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Capsule().fill(Theme.accent).frame(width: 3, height: 16)
                        Text(title).font(Typo.section()).foregroundStyle(Theme.text).lineLimit(1)
                        Text(addon.manifest.name).font(Typo.caption()).foregroundStyle(Theme.text3).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 32)
                    .padding(.horizontal, Theme.pad)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: Theme.posterGap) {
                            if let metas {
                                ForEach(Array(metas.prefix(30).enumerated()), id: \.element.id) { j, m in
                                    card(m, j)
                                }
                            } else {
                                ForEach(0..<4, id: \.self) { _ in
                                    SkeletonBox(width: Self.cardW, height: (Self.cardW * 1.5).rounded(), radius: Theme.Radius.poster)
                                }
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    // QBB2-21: momentum with a soft snap to the nearest card (the row still rubber-bands at both ends).
                    .scrollTargetBehavior(.viewAligned)
                    .frame(height: (Self.cardW * 1.5).rounded())
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("row.addon.\(index)")
            }
        }
        .task { await load() }
        .sheet(item: $ownTitle) { m in
            AddonTitleSheet(addon: addon, meta: m) { ownTitle = nil }
                .presentationDetents([.large])
                // QBB2-19 (Liquid Glass UI Dialog): the system glass sheet on iOS 26.
                .glassSheetBackground(Theme.bg)
        }
    }

    private var title: String {
        let n = catalog.name.trimmingCharacters(in: .whitespaces)
        let kind = catalog.type == "series" ? L("مسلسلات") : (catalog.type == "movie" ? L("أفلام") : "")
        // "Popular" alone says little: the kind is added ("Popular · أفلام").
        return kind.isEmpty ? n : "\(n) · \(kind)"
    }

    private func card(_ m: AddonMeta, _ j: Int) -> some View {
        Button {
            open(m)
        } label: {
            ZStack {
                Theme.placeholder
                URLImage(url: m.poster, pixel: Screen.pixels(Self.cardW * 1.5))
                if m.poster == nil {
                    Text(m.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)
                        .padding(8)
                }
                if opening == m.id {
                    Color.black.opacity(0.45)
                    SiteSpinner(size: .lg)
                }
            }
            .frame(width: Self.cardW, height: (Self.cardW * 1.5).rounded())
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
        }
        .buttonStyle(CardPressStyle(haptic: false))
        .disabled(m.imdbID == nil && !AddonTitle.isOwn(m.id, of: addon.manifest, type: m.type))
        .accessibilityLabel(m.name)
        .accessibilityIdentifier("card.addon.\(index).\(j)")
    }

    private func load() async {
        let key = AddonCatalogCache.key(addon, catalog)
        if let hit = AddonCatalogCache.lists[key] {
            metas = hit
            return
        }
        // QBB2-14: the list kept on the phone paints at once (no skeleton on launch) and also offline; it is read off
        // the main thread. Under 30 minutes old it is used as is, otherwise it stays on screen while the add-on is
        // asked again; if that ask fails the saved list stays (before: no list kept, the row vanished offline).
        let diskKey = AddonCatalogDisk.cacheKey(key)
        let saved = await Task.detached(priority: .userInitiated) { () -> (list: [AddonMeta], date: Date)? in
            guard let e = Services.cache.entry(for: diskKey), let list = AddonCatalogDisk.decode(e.data), !list.isEmpty else { return nil }
            return (list, e.date)
        }.value
        guard !Task.isCancelled else { return }
        if let saved {
            metas = saved.list
            if AddonCatalogDisk.isFresh(savedAt: saved.date, now: Date()),
               AddonCatalogCache.refreshedAt.map({ saved.date > $0 }) ?? true {
                AddonCatalogCache.lists[key] = saved.list
                return
            }
        }
        let list: [AddonMeta]
        do {
            list = try await PlaybackServices.addonClient.catalog(addon, catalog)
        } catch {
            guard !Task.isCancelled else { return }
            // Not reachable: the saved list stays; with none, the row is left out as before.
            if saved == nil { metas = [] }
            return
        }
        guard !Task.isCancelled else { return }
        if !list.isEmpty { AddonCatalogCache.lists[key] = list }
        // Kept for the next launch (an empty answer is kept too, so an old list is not shown again).
        Task.detached(priority: .utility) {
            if let data = AddonCatalogDisk.encode(list) { Services.cache.store(data, for: diskKey) }
        }
        metas = list
    }

    /// Finds the title on TMDB by its IMDb id, then opens its page like any other card.
    private func open(_ m: AddonMeta) {
        if m.imdbID == nil, AddonTitle.isOwn(m.id, of: addon.manifest, type: m.type) {
            Haptics.press()
            ownTitle = m
            return
        }
        guard let imdb = m.imdbID, opening == nil else { return }
        Haptics.press()
        opening = m.id
        let kind: MediaKind? = m.type == "series" ? .tv : (m.type == "movie" ? .movie : nil)
        Task {
            let item = (await QBLog.attempt("addons", "tmdb.item", { try await app.tmdb.item(imdb: imdb, kind: kind) })) ?? nil
            opening = nil
            if let item {
                present(.title(item, source: "addon|\(item.id)"))
            } else {
                Haptics.error()
            }
        }
    }
}
