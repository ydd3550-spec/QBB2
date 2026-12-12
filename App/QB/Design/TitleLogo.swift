import SwiftUI
import QBKit

/// QBB2-19 (TryBox): the title's own logo art drawn over a wide picture (search rows, متابعة المشاهدة cards).
/// Read from the cached art first, then once from TMDB; nothing is drawn until a logo is known (the picture alone
/// is shown, never a guessed text). The logo is planned for its box at the screen's pixel scale, so it is never an
/// upscaled bitmap.
struct TitleLogo: View {
    let item: MediaItem
    let width: CGFloat
    let height: CGFloat
    var alignment: Alignment = .bottomTrailing
    @EnvironmentObject private var app: AppState
    @State private var logo: String?

    var body: some View {
        ZStack(alignment: alignment) {
            Color.clear
            if let logo {
                RemoteImage(path: logo, kind: .logo, width: width, height: height, mode: .fit)
                    .frame(width: width, height: height, alignment: alignment)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 1)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(Motion.fade, value: logo)
        .task(id: item.id) {
            if let c = app.tmdb.cachedArt(item.kind, item.tmdbID) { logo = c.logoPath; return }
            if let a = await app.tmdb.art(item.kind, item.tmdbID) { logo = a.logoPath }
        }
    }
}

/// QBB2-19 (TryBox): the round grey header buttons beside a page title (صندوقي sort and search, بحث downloads).
/// 40 pt circle, 44 pt hit.
struct HeaderCircleIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.text)
            // QBB2-26 (compact): 32 pt glass circle (was 40); the tap area stays 44 pt.
            .frame(width: Theme.headerIcon, height: Theme.headerIcon)
            .liquidGlass(Circle())
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

/// Mix: a page's big title (بحث, صندوقي, التنزيلات) in the display style, 34 pt heavy (QBB2-19 had 24).
struct PageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(Typo.largeTitle()).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
    }
}
