import SwiftUI
import QBKit

/// صندوقي: the watchlist, filtered by الكل / أفلام / مسلسلات.
struct MyBoxView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("myboxFilter") private var filterRaw = SearchFilter.all.rawValue

    private var filter: Binding<SearchFilter> {
        Binding(get: { SearchFilter(rawValue: filterRaw) ?? .all }, set: { filterRaw = $0.rawValue })
    }

    private var items: [MediaItem] {
        let f = filter.wrappedValue
        return f == .all ? library.items : library.items.filter { $0.kind.rawValue == f.rawValue }
    }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - 16) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("صندوقي")).font(Typo.largeTitle()).foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.pad)
                        .padding(.top, 8)
                    Segmented(options: SearchFilter.allCases, title: { $0.title }, selection: filter, idPrefix: "mybox.filter")
                        .padding(.horizontal, Theme.pad)
                    HStack(spacing: 8) {
                        Text(L("قائمتك")).font(Typo.section()).foregroundStyle(Theme.text)
                        if !items.isEmpty {
                            Text("\(items.count)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Color.white, in: Capsule())
                                .contentTransition(.numericText(value: Double(items.count)))
                                .accessibilityIdentifier("mybox.count")
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    if items.isEmpty {
                        EmptyStateCard(icon: "bookmark.fill", title: L("قائمتك فاضية"),
                                       message: L("أضف أعمالًا من صفحة أي عمل بزر صندوقي"))
                            .transition(.opacity)
                            .accessibilityIdentifier("mybox.empty")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                CardLink(item: item, source: "mybox|\(item.id)", identifier: "mybox.item.\(i)") {
                                    PosterCard(item: item, width: col)
                                }
                                .transition(.modal)
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    TabBarSpacer()
                }
                .animation(Motion.open, value: items.map(\.id))
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .screenID("mybox")
    }
}
