import SwiftUI
import QBKit

/// QBB2-24 Kids Safe Mode Home: no hero, no settings, a few cheerful rows of big posters. Films under the profile's
/// certification (TMDB US, never adult); Arabic first (Arabic-language kids shows - TMDB has no dub data - then Arabic
/// titles at the front of every row); a new Kids profile also starts with Arabic sound + Arabic dub picked first.
struct KidsHomeView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var profiles = ProfileManager.shared
    @State private var rows: [String: [MediaItem]] = [:]
    @State private var loaded = false

    private static let posterWidth: CGFloat = 150

    var body: some View {
        let list = KidsGate.rows(profiles.active.rating)
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 26) {
                header
                HomeContinueRow()
                ForEach(list) { row in
                    if let items = rows[row.id], !items.isEmpty {
                        rowView(row, items)
                    }
                }
                if loaded && rows.values.allSatisfy(\.isEmpty) {
                    Text(L("ما قدرنا نجيب المحتوى الحين، جرّب بعد شوي"))
                        .readingFont(15, weight: .semibold, relativeTo: .body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                        .accessibilityIdentifier("kids.empty")
                } else if !loaded && rows.isEmpty {
                    ProgressView().tint(Theme.accent).frame(maxWidth: .infinity).padding(.top, 40)
                }
                PageEndSpacer()
            }
        }
        .scrollIndicators(.hidden)
        // Stage 2 (Pear): a soft accent glow at the top of the page.
        .background {
            ZStack {
                Theme.bg
                PageGlow()
            }
            .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: profiles.active.rating) { await load(list) }
        .screenID("kids.home")
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("أهلًا %@", profiles.active.shownName))
                    .typeStyle(.title)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(L("وش نشوف اليوم؟"))
                    .readingFont(15, weight: .semibold, relativeTo: .body)
                    .foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 8)
            ProfileHeaderButton()
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 8)
    }

    private func rowView(_ row: KidsGate.Row, _ items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            HStack(spacing: 8) {
                Text(verbatim: Self.emoji(row.id)).font(.system(size: 22))
                Text(Self.title(row.id))
                    .typeStyle(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.pad)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        CardLink(item: item, source: "\(row.id)|\(item.id)") {
                            PosterCard(item: item, width: Self.posterWidth)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .frame(height: (Self.posterWidth * CGFloat(1.5)).rounded())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kids.row.\(row.id)")
    }

    private func load(_ list: [KidsGate.Row]) async {
        let tmdb = app.tmdb
        let age = Services.Age.list
        // The cache first (instant), then the network.
        var first: [String: [MediaItem]] = [:]
        for r in list {
            if let c = tmdb.cachedItems(Endpoint(r.path, r.query), kind: r.kind) { first[r.id] = Self.clean(c) }
        }
        if !first.isEmpty { apply(first) }
        let fresh = await withTaskGroup(of: (String, [MediaItem]?).self) { group -> [String: [MediaItem]] in
            for r in list {
                let e = Endpoint(r.path, r.query), kind = r.kind, id = r.id
                group.addTask { (id, await QBLog.attempt("kids", "tmdb.items", { try await tmdb.items(e, kind: kind, maxAge: age) })) }
            }
            var out: [String: [MediaItem]] = [:]
            for await (id, items) in group { if let items { out[id] = Self.clean(items) } }
            return out
        }
        if !fresh.isEmpty { apply(fresh) }
        loaded = true
    }

    private func apply(_ found: [String: [MediaItem]]) {
        var next = rows
        for (k, v) in found { next[k] = v; for i in v { ProfileGate.vetted.insert(i.id) } }
        if next != rows { rows = next }
    }

    /// Never a blocked genre, Arabic titles first, 20 at most.
    nonisolated static func clean(_ items: [MediaItem]) -> [MediaItem] {
        let safe = items.filter { Set($0.genreIDs).isDisjoint(with: KidsGate.blockedGenres) }
        return Array(KidsGate.arabicFirst(safe).prefix(20))
    }

    static func title(_ id: String) -> String {
        switch id {
        case "kids.arabic": return L("عربي للأطفال")
        case "kids.cartoon": return L("أفلام كرتون")
        case "kids.family": return L("أفلام عائلية")
        default: return L("مسلسلات أطفال")
        }
    }

    static func emoji(_ id: String) -> String {
        switch id {
        case "kids.arabic": return "🌙"
        case "kids.cartoon": return "🎨"
        case "kids.family": return "🍿"
        default: return "📺"
        }
    }
}
