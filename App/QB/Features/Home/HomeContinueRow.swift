import SwiftUI
import QBKit

/// متابعة المشاهدة on Home (item 22): the titles he is in the middle of, newest first. A tap opens the player on the
/// same episode at the exact second he stopped; a finished title leaves the row by itself. Hidden when empty.
struct HomeContinueRow: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var historyStore = HistoryStore.shared
    /// Mix: the continue cards wear the snow cap while Home shows a Christmas row.
    var snowSeason = false

    var body: some View {
        let list = historyStore.history.continueWatching()
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("متابعة المشاهدة"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Theme.posterGap) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                            ContinueCard(entry: e, index: i, idPrefix: "home.continue") {
                                app.playback = DownloadManager.shared.playbackRequest(item: e.item, details: nil, season: e.season,
                                                                                      episode: e.episode, episodeName: e.episodeName)
                            } onRemove: {
                                withAnimation(Motion.open) { historyStore.remove(e.item) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                // QBB2-21: momentum with a soft snap to the nearest card (the row still rubber-bands at both ends).
                .scrollTargetBehavior(.viewAligned)
                .frame(height: ContinueCard.height)
            }
            .environment(\.snowSeason, snowSeason)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.continueRow")
        }
    }
}
