import SwiftUI

/// التنزيلات. Downloading arrives with the player in phase 2; for now an honest empty state (no dead buttons).
struct DownloadsView: View {
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("التنزيلات")).font(Typo.largeTitle()).foregroundStyle(Theme.text)
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 8)
                EmptyStateCard(icon: "arrow.down", title: L("لا توجد تنزيلات بعد"),
                               message: L("الأعمال اللي تنزّلها تظهر هنا وتقدر تشاهدها بدون إنترنت"))
                    .riseIn(0)
                    .accessibilityIdentifier("downloads.empty")
                TabBarSpacer()
            }
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .screenID("downloads")
    }
}
