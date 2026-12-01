import SwiftUI
import QBKit

/// Full-bleed hero: textless poster art (or the backdrop), logo title art, genres and rating,
/// تشغيل + صندوقي. Rotates every 7 s while visible; swipe to change.
struct HeroCarousel: View {
    @ObservedObject var model: HomeModel
    let active: Bool
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.layoutDirection) private var direction
    @State private var index = 0
    @State private var width: CGFloat = 0

    static let aspect: CGFloat = 1.42   // height / width

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .bottom) {
                Theme.placeholder
                if model.hero.isEmpty {
                    if let error = model.heroFailed {
                        ErrorRetry(message: error) { Task { await model.loadHero(force: true) } }
                            .padding(.bottom, 60)
                    }
                } else {
                    let item = model.hero[min(index, model.hero.count - 1)]
                    ZStack {
                        artwork(item, w: w, h: h)
                            .id(item.id)
                            .transition(.opacity.animation(Motion.hero))
                    }
                    .frame(width: w, height: h)
                    .clipped()
                    scrims
                    info(item, w: w)
                        .id("info-\(item.id)")
                        .transition(.opacity.animation(Motion.smoothOut(Motion.Duration.slow)))
                        .padding(.horizontal, 24)
                        .padding(.bottom, 18)
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(swipe)
        }
        .aspectRatio(1 / Self.aspect, contentMode: .fit)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: "\(index)-\(active)-\(phase == .active)-\(model.hero.count)") { await rotate() }
    }

    // MARK: art

    @ViewBuilder
    private func artwork(_ item: MediaItem, w: CGFloat, h: CGFloat) -> some View {
        let art = model.heroArt[item.id]
        if let poster = art?.textlessPosterPath {
            RemoteImage(path: poster, kind: .poster, width: w, height: h)
                .frame(width: w, height: h)
        } else if art != nil || model.heroArtDone {
            RemoteImage(path: item.backdropPath, kind: .backdrop, width: w, height: h)
                .frame(width: w, height: h)
        } else {
            Theme.placeholder.frame(width: w, height: h)
        }
    }

    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
            Spacer()
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black.opacity(0.65), location: 0.45),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 330)
        }
        .allowsHitTesting(false)
    }

    // MARK: info

    private func info(_ item: MediaItem, w: CGFloat) -> some View {
        VStack(spacing: 12) {
            NavigationLink(value: Route.title(item)) {
                titleArt(item, w: w)
            }
            .buttonStyle(PressStyle())
            .riseIn(0)

            Text(meta(item))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .riseIn(1)

            HStack(spacing: 10) {
                NavigationLink(value: Route.title(item)) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 15, weight: .bold))
                        Text(L("تشغيل")).font(Typo.button())
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(PressStyle())

                let saved = library.contains(item)
                SecondaryButton(title: L("صندوقي"), icon: saved ? "checkmark" : "plus") {
                    app.toggleLibrary(item)
                }
            }
            .riseIn(2)

            if model.hero.count > 1 { dots }
        }
    }

    @ViewBuilder
    private func titleArt(_ item: MediaItem, w: CGFloat) -> some View {
        if let logo = model.heroArt[item.id]?.logoPath {
            RemoteImage(path: logo, kind: .logo, width: min(260, w * 0.66), height: 96, mode: .fit)
                .frame(width: min(260, w * 0.66), height: 96)
                .accessibilityLabel(item.title)
        } else {
            Text(item.title)
                .font(.system(size: 32, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
        }
    }

    private func meta(_ item: MediaItem) -> String {
        var parts: [String] = item.genreIDs.prefix(2).compactMap { app.genreNames[$0] }
        if let y = item.year { parts.append(y) }
        if let r = item.ratingText { parts.append("★ \(r)") }
        if parts.isEmpty { parts.append(item.kind == .movie ? L("فيلم") : L("مسلسل")) }
        return parts.joined(separator: "  ·  ")
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<model.hero.count, id: \.self) { i in
                Capsule()
                    .fill(i == index ? Color.white : Color.white.opacity(0.35))
                    .frame(width: i == index ? 18 : 6, height: 6)
            }
        }
        .animation(Motion.open, value: index)
        .padding(.top, 2)
        .accessibilityHidden(true)
    }

    // MARK: rotation

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { v in
                guard abs(v.translation.width) > 50, abs(v.translation.width) > abs(v.translation.height) else { return }
                // Toward the reading direction is "next".
                let forward = direction == .rightToLeft ? v.translation.width > 0 : v.translation.width < 0
                step(forward ? 1 : -1)
            }
    }

    private func step(_ delta: Int) {
        let n = model.hero.count
        guard n > 1 else { return }
        index = (index + delta + n) % n
    }

    private func rotate() async {
        guard active, phase == .active, model.hero.count > 1 else { return }
        prefetchNext()
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        guard !Task.isCancelled else { return }
        step(1)
    }

    /// Warm the next slide's art so the cross-fade never shows a gap.
    private func prefetchNext() {
        let n = model.hero.count
        guard n > 1 else { return }
        let next = model.hero[(index + 1) % n]
        guard width > 0 else { return }
        let w = width, h = w * Self.aspect
        if let poster = model.heroArt[next.id]?.textlessPosterPath {
            if let url = TMDBImage.url(poster, .poster, pixelWidth: Screen.pixels(w)) {
                ImagePipeline.shared.prefetch([url], pixel: Screen.pixels(w * 1.5))
            }
        } else if let url = TMDBImage.url(next.backdropPath, .backdrop, pixelWidth: Screen.pixels(h * 16 / 9)) {
            ImagePipeline.shared.prefetch([url], pixel: Screen.pixels(h * 16 / 9))
        }
    }
}
