import SwiftUI
import QBKit

/// Every title card in the app: instant press (haptic on the tap, QBB2-15), opens Details as a card sheet, long-press
/// peek with quick actions (My Box, trailer, share), and a quiet Details prefetch when it rests on screen.
struct CardLink<Label: View>: View {
    let item: MediaItem
    let source: String
    let identifier: String?
    let label: () -> Label
    // No @EnvironmentObject AppState here: every card on screen observed it, so any app-wide change (a tab, the
    // player, a sheet) redrew every card at once and taps felt late. The app is read without observing.
    @Environment(\.present) private var present
    /// QBB2-21: where this card is on screen, kept without redrawing (a plain box, not observed), so the Details card
    /// can grow out of it.
    @State private var placement = CardFrameBox()

    init(item: MediaItem, source: String, identifier: String? = nil, @ViewBuilder label: @escaping () -> Label) {
        self.item = item
        self.source = source
        self.identifier = identifier
        self.label = label
    }

    var body: some View {
        Button {
            // QBB2-15: the haptic comes with the tap that opens the title (was on touch-down, so a finger that
            // landed on a card and then scrolled the row buzzed for nothing). The press look is unchanged.
            Haptics.press()
            CardStack.shared.offerSource(placement.rect)
            present(.title(item, source: source))
        } label: {
            label()
        }
        .buttonStyle(CardPressStyle(haptic: false))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { placement.rect = $0 }
        .modifier(CardMenu(item: item))
        .onAppear { if let app = AppState.current { DetailsPrefetcher.shared.appeared(item, tmdb: app.tmdb) } }
        .onDisappear { DetailsPrefetcher.shared.disappeared(item) }
        .accessibilityIdentifier(identifier ?? "card.\(item.id)")
    }
}

/// QBB2-21: a card's last frame on screen. A class held in @State and never published, so the scroll writing it
/// every frame redraws nothing.
final class CardFrameBox {
    var rect: CGRect = .zero
}

/// Long-press peek: a rich preview card and three quick actions.
struct CardMenu: ViewModifier {
    let item: MediaItem
    @EnvironmentObject private var library: LibraryStore
    private var app: AppState? { AppState.current }

    func body(content: Content) -> some View {
        let saved = library.contains(item)
        let genres = item.genreIDs.prefix(2).compactMap { app?.genreNames[$0] }.joined(separator: " · ")
        return content.contextMenu {
            Button {
                Haptics.confirm()
                library.toggle(item)
            } label: {
                Label(saved ? L("أزل من صندوقي") : L("أضف لصندوقي"), systemImage: saved ? "checkmark" : "plus")
            }
            Button {
                Task { let ok = await app?.playTrailer(item) ?? false; if !ok { Haptics.error() } }
            } label: {
                Label(L("شاهد الإعلان"), systemImage: "play.rectangle.fill")
            }
            if let url = URL(string: "https://www.themoviedb.org/\(item.kind.rawValue)/\(item.tmdbID)") {
                ShareLink(item: url, subject: Text(item.title)) {
                    Label(L("مشاركة"), systemImage: "square.and.arrow.up")
                }
            }
        } preview: {
            PeekCard(item: item, genres: genres, saved: saved)
                .onAppear { StreamWarmer.shared.rested(item, dwell: 0.6) }   // QBB2-25: long-press focus
        }
    }
}

struct PeekCard: View {
    let item: MediaItem
    let genres: String
    let saved: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                            width: 320, height: 180, quality: .row)
                    .frame(width: 320, height: 180)
                    .background(Theme.placeholder)
                LinearGradient(colors: [.clear, Theme.layer2], startPoint: .center, endPoint: .bottom)
                    .frame(width: 320, height: 180)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title).font(.system(size: 19, weight: .heavy)).foregroundStyle(.white).lineLimit(2)
                HStack(spacing: 8) {
                    if let r = item.ratingText { GoldScore(text: r) }
                    if let y = item.year { Text(y).font(Typo.secondary()).foregroundStyle(Theme.text2) }
                    Text(item.kind == .movie ? L("فيلم") : L("مسلسل")).font(Typo.secondary()).foregroundStyle(Theme.text2)
                    if saved {
                        Image(systemName: "bookmark.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                    }
                }
                if !genres.isEmpty {
                    Text(genres).font(Typo.caption()).foregroundStyle(Theme.text3).lineLimit(1)
                }
                if !item.overview.isEmpty {
                    Text(item.overview)
                        .font(.system(size: 13))
                        .lineSpacing(2)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(4)
                        .textDirection(SmartSearch.hasArabic(item.overview) ? "ar" : "en")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(width: 320)
        .background(Theme.layer2)
    }
}
