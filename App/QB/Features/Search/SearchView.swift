import SwiftUI
import QBKit

enum SearchFilter: String, CaseIterable, Hashable {
    case all, movie, tv
    var title: String {
        switch self {
        case .all: L("الكل")
        case .movie: L("أفلام")
        case .tv: L("مسلسلات")
        }
    }
}

/// Search: instant local suggestions while typing, debounced network search (300 ms, stale requests
/// cancelled, cached results), recent searches and suggested titles when empty.
struct SearchView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var memory: SearchMemory
    @State private var query = ""
    @State private var filter: SearchFilter = .all
    @State private var results: [MediaItem] = []
    @State private var searching = false
    @State private var error: String?
    @State private var suggested: [MediaItem] = []
    @FocusState private var focused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("بحث")).font(Typo.largeTitle()).foregroundStyle(Theme.text)
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 8)
                field
                if trimmed.isEmpty {
                    emptyState
                } else {
                    Segmented(options: SearchFilter.allCases, title: { $0.title }, selection: $filter)
                        .padding(.horizontal, Theme.pad)
                    resultsList
                }
                TabBarSpacer()
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: trimmed) { await search(trimmed) }
        .task { await loadSuggested() }
    }

    // MARK: field

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text2)
            TextField("", text: $query, prompt: Text(L("ابحث عن أفلام ومسلسلات…")).foregroundStyle(Theme.text3))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.text)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { memory.remember(trimmed) }
            if !query.isEmpty {
                Button {
                    withAnimation(Motion.quickFade) { query = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.text2)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(PressStyle(scale: 0.9))
                .accessibilityLabel(L("مسح"))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(focused ? Color.white.opacity(0.35) : Theme.hairline, lineWidth: focused ? 1 : 0.5))
        .animation(Motion.quickFade, value: focused)
        .padding(.horizontal, Theme.pad)
    }

    // MARK: empty

    @ViewBuilder
    private var emptyState: some View {
        if !memory.recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("عمليات البحث الأخيرة")).font(Typo.section()).foregroundStyle(Theme.text)
                    Spacer()
                    Button(L("مسح")) { withAnimation(Motion.quickFade) { memory.clearRecent() } }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .buttonStyle(PressStyle())
                }
                .padding(.horizontal, Theme.pad)
                FlowChips(items: memory.recent) { q in query = q }
                    .padding(.horizontal, Theme.pad)
            }
        }
        if !suggested.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("مسلسلات وأفلام مقترحة")).font(Typo.section()).foregroundStyle(Theme.text)
                    .padding(.horizontal, Theme.pad)
                    .padding(.bottom, 8)
                LazyVStack(spacing: 12) {
                    ForEach(Array(suggested.prefix(12).enumerated()), id: \.element.id) { i, item in
                        ResultRow(item: item).riseIn(i)
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
    }

    // MARK: results

    private var filtered: [MediaItem] {
        filter == .all ? results : results.filter { $0.kind.rawValue == filter.rawValue }
    }

    @ViewBuilder
    private var resultsList: some View {
        let local = memory.suggestions(trimmed).filter { s in !results.contains { $0.id == s.id } }
        let list = filtered
        if list.isEmpty && searching {
            // Instant local matches while the network answers.
            if local.isEmpty {
                HStack { Spacer(); ProgressView().tint(.white); Spacer() }.padding(.top, 30)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(local.filter { filter == .all || $0.kind.rawValue == filter.rawValue }) { ResultRow(item: $0) }
                }
                .padding(.horizontal, Theme.pad)
            }
        } else if let error, list.isEmpty {
            ErrorRetry(message: error) { Task { await search(trimmed, force: true) } }
        } else if list.isEmpty {
            EmptyStateCard(icon: "magnifyingglass", title: L("ما لقينا نتائج"), message: L("جرّب اسمًا آخر أو اكتبه بالإنجليزي"))
                .padding(.top, 10)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(list) { item in ResultRow(item: item) }
            }
            .padding(.horizontal, Theme.pad)
            .animation(Motion.quickFade, value: list.map(\.id))
        }
    }

    // MARK: loading

    private func search(_ q: String, force: Bool = false) async {
        guard q.count >= 2 else {
            results = []; error = nil; searching = false
            return
        }
        searching = true
        // Debounce: a new keystroke cancels this task before the request starts.
        if !force {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
        }
        let endpoint = Endpoint("search/multi", ["query": q, "include_adult": "false", "page": "1"])
        if let cached = app.tmdb.cachedItems(endpoint, kind: nil), !cached.isEmpty { results = Self.rank(cached) }
        do {
            let items = try await app.tmdb.items(endpoint, kind: nil, maxAge: Services.Age.search)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quickFade) { results = Self.rank(items) }
            error = nil
            memory.index(items)
        } catch {
            guard !Task.isCancelled else { return }
            if results.isEmpty { self.error = Services.message(error) }
        }
        searching = false
    }

    /// Titles with artwork and votes first, keeping TMDB's order otherwise.
    static func rank(_ items: [MediaItem]) -> [MediaItem] {
        let withArt = items.filter { $0.posterPath != nil || $0.backdropPath != nil }
        return withArt.isEmpty ? items : withArt
    }

    private func loadSuggested() async {
        let e = Endpoint("trending/all/week")
        if suggested.isEmpty, let cached = app.tmdb.cachedItems(e, kind: nil) { suggested = cached }
        if let items = try? await app.tmdb.items(e, kind: nil, maxAge: Services.Age.list), items != suggested {
            suggested = items
            memory.index(items)
        }
    }
}

/// Result row: wide thumbnail, title, meta, play-style chevron circle.
struct ResultRow: View {
    let item: MediaItem
    @EnvironmentObject private var memory: SearchMemory

    var body: some View {
        NavigationLink(value: Route.title(item)) {
            HStack(spacing: 12) {
                RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop, width: 132, height: 74)
                    .frame(width: 132, height: 74)
                    .background(Theme.placeholder)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(MetaLine.short(item)).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 32, height: 32)
                    .overlay(Circle().strokeBorder(Theme.hairlineStrong, lineWidth: 1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .simultaneousGesture(TapGesture().onEnded { memory.remember(item.title) })
    }
}

/// Wrapping chips (recent searches).
struct FlowChips: View {
    let items: [String]
    let tap: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { q in
                Button { tap(q) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 12, weight: .semibold))
                        Text(q).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

/// Simple wrapping layout.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
