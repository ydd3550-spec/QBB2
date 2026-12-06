import SwiftUI
import QBKit

/// متابعة المشاهدة on Home (item 22): the titles he is in the middle of, newest first. A tap opens the player on the
/// same episode at the exact second he stopped; a finished title leaves the row by itself. Hidden when empty.
struct HomeContinueRow: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var historyStore = HistoryStore.shared

    var body: some View {
        let list = historyStore.history.continueWatching()
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("متابعة المشاهدة"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                            ContinueCard(entry: e, index: i, idPrefix: "home.continue") {
                                app.playback = DownloadManager.shared.playbackRequest(item: e.item, details: nil, season: e.season,
                                                                                      episode: e.episode, episodeName: e.episodeName)
                            } onRemove: {
                                withAnimation(Motion.open) { historyStore.remove(e.item) }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    .noBounce()
                }
                .scrollIndicators(.hidden)
                .frame(height: ContinueCard.height)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.continueRow")
        }
    }
}
