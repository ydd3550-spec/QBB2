import SwiftUI
import QBKit

/// Shown from the Play tap until the film is ready: the title's art cycling slowly behind (Ken Burns cross-fades),
/// the logo revealing itself, a thin progress line, the add-ons that answered, and fine meta text. Every source
/// check happens while this is up. When nothing can play, it ends calmly with a short message and a way on.
struct PreparingView: View {
    let request: PlaybackRequest
    @ObservedObject var player: PlayerController
    let onClose: () -> Void
    let onSources: () -> Void
    /// "مصدر ثاني": the sources side panel over this screen.
    let onOtherSource: () -> Void
    let onRetry: () -> Void
    @State private var slide = 0
    @State private var logoIn = false

    private var details: MediaDetails? { request.details }
    private var item: MediaItem { request.item }
    private var ended: Bool {
        switch player.phase {
        case .noAddons, .noMatch, .failed: return true
        default: return false
        }
    }

    /// Backdrops of the title (textless first, as the gallery orders them), then the poster when there are none.
    private var art: [(path: String, kind: TMDBImage.Kind)] {
        var paths: [String] = []
        if let b = details?.item.backdropPath ?? item.backdropPath { paths.append(b) }
        for g in details?.gallery ?? [] where g.aspect > 1.4 && !paths.contains(g.path) { paths.append(g.path) }
        if paths.isEmpty, let p = item.posterPath { return [(path: p, kind: TMDBImage.Kind.poster)] }
        return paths.prefix(6).map { (path: $0, kind: TMDBImage.Kind.backdrop) }
    }

    static func episodeLine(_ r: PlaybackRequest) -> String? {
        guard let s = r.season, let e = r.episode else { return nil }
        let base = L("الموسم %@ · الحلقة %@", "\(s)", "\(e)")
        if let n = r.episodeName, !n.isEmpty { return base + " · " + n }
        return base
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                              height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            let landscape = geo.size.width > geo.size.height
            ZStack {
                backdrop(size)
                    .frame(width: size.width, height: size.height)
                    .position(x: geo.size.width / 2 + (geo.safeAreaInsets.trailing - geo.safeAreaInsets.leading) / 2,
                              y: geo.size.height / 2 + (geo.safeAreaInsets.bottom - geo.safeAreaInsets.top) / 2)
                VStack(spacing: landscape ? 14 : 18) {
                    titleArt(width: min(geo.size.width * (landscape ? 0.42 : 0.72), 380), height: landscape ? 96 : 110)
                    if let line = Self.episodeLine(request) {
                        Text(line)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                    }
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                            .accessibilityIdentifier("prepare.meta")
                    }
                    Group {
                        if ended {
                            message
                                .transition(.opacity)
                        } else {
                            progressBlock
                                .transition(.opacity)
                        }
                    }
                    .padding(.top, landscape ? 6 : 14)
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 32)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .animation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.4), value: ended)

                VStack {
                    HStack {
                        PlayerRoundButton(icon: "xmark", size: 40, label: L("إغلاق")) { onClose() }
                            .accessibilityIdentifier("prepare.close")
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: art.count) {
            guard art.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_200_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: Motion.reduceMotion ? 0.6 : 1.4)) { slide = (slide + 1) % art.count }
            }
        }
        .onAppear {
            withAnimation(Motion.reduceMotion ? Motion.fade : Motion.expoOut(1.2)) { logoIn = true }
        }
        .screenID("prepare.screen")
    }

    // MARK: backdrop: slow zoom on each picture, cross-fade between them, dark vignette for the text

    private func backdrop(_ size: CGSize) -> some View {
        ZStack {
            Color.black
            let list = art
            if !list.isEmpty {
                let a = list[slide % list.count]
                KenBurnsImage(path: a.path, kind: a.kind, size: size)
                    .id("\(slide)-\(a.path)")
                    .transition(.opacity)
            }
            Color.black.opacity(0.52)
            RadialGradient(colors: [.clear, .black.opacity(0.9)], center: .center,
                           startRadius: min(size.width, size.height) * 0.25, endRadius: max(size.width, size.height) * 0.72)
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: title: logo art revealing (wipe + fade-scale), or the name with letters settling in

    @ViewBuilder
    private func titleArt(width: CGFloat, height: CGFloat) -> some View {
        let reduce = Motion.reduceMotion
        if let logo = details?.logoPath {
            RemoteImage(path: logo, kind: .logo, width: width, height: height, mode: .fit)
                .frame(width: width, height: height)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: reduce || logoIn ? width : 0)
                }
                .scaleEffect(reduce || logoIn ? 1 : 0.94)
                .opacity(logoIn ? 1 : 0)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(item.title)
                .accessibilityIdentifier("prepare.title")
        } else {
            Text(item.title)
                .font(.system(size: 34, weight: .bold))
                .tracking(reduce || logoIn ? 0.5 : 8)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: width)
                .opacity(logoIn ? 1 : 0)
                .accessibilityIdentifier("prepare.title")
        }
    }

    // MARK: meta: year · runtime · rating · quality

    private var meta: String {
        var parts: [String] = []
        if let y = item.year { parts.append(y) }
        if item.kind == .movie, let r = Format.runtime(details?.runtime) { parts.append(r) }
        if let r = item.ratingText { parts.append(r) }
        if let q = player.quality { parts.append(q >= 2160 ? "4K" : "\(q)p") }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: progress: thin white line, what it is doing, the add-ons that answered

    private var status: String {
        switch player.phase {
        case .searching:
            if player.found == 1 { return L("وجدنا مصدر واحد") }
            if player.found > 1 { return L("وجدنا %@ مصادر", "\(player.found)") }
            return L("نبحث في مصادرك")
        case .checking: return L("نتأكد من اللغة والصورة")
        default: return L("جاهز")
        }
    }

    private var progressBlock: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16)).frame(width: 176, height: 3)
                Capsule().fill(Color.white).frame(width: max(6, 176 * min(1, max(0.04, player.progress))), height: 3)
            }
            .frame(width: 176, alignment: .leading)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
            Text(status)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text)
                .contentTransition(.opacity)
                .animation(Motion.fade, value: status)
                .accessibilityIdentifier("prepare.status")
            if !player.answered.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(player.answered.prefix(4)), id: \.self) { name in
                        Text(name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .transition(Motion.reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("prepare.addons")
            }
        }
    }

    // MARK: calm ending when nothing can play

    /// Every source was already tried quietly before this shows. Nothing played: one short line and one way on
    /// (another source); the X at the top goes back to the title's page.
    private var message: some View {
        let title: String, text: String?
        switch player.phase {
        case .noAddons:
            title = L("ما عندك مصادر بعد")
            text = L("أضف إضافة تشغيل برابطها، وبعدها اضغط تشغيل مرة ثانية.")
        case .noMatch:
            title = L("ما لقينا هذا العمل في مصادرك")
            text = L("جرّب تضيف إضافة ثانية، أو ارجع له بعدين.")
        default:
            title = L("ما اشتغل هالمصدر")
            text = nil
        }
        return VStack(spacing: 10) {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("prepare.title.message")
            if let text {
                Text(text)
                    .font(Typo.secondary())
                    .foregroundStyle(Theme.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                switch player.phase {
                case .noAddons:
                    PrimaryButton(title: L("أضف مصدر"), icon: "plus", height: 44) { onSources() }
                        .frame(width: 170)
                        .accessibilityIdentifier("prepare.addSource")
                case .noMatch:
                    SecondaryButton(title: L("المصادر"), height: 44) { onSources() }
                        .frame(width: 150)
                        .accessibilityIdentifier("prepare.sources")
                    PrimaryButton(title: L("رجوع"), height: 44) { onClose() }
                        .frame(width: 150)
                        .accessibilityIdentifier("prepare.back")
                default:
                    PrimaryButton(title: L("مصدر ثاني"), height: 44) { onOtherSource() }
                        .frame(width: 180)
                        .accessibilityIdentifier("prepare.otherSource")
                }
            }
            .padding(.top, 8)
        }
        .screenID("prepare.message")
    }
}

/// One picture with a slow zoom (Ken Burns). Reduce Motion: still picture, fades only.
private struct KenBurnsImage: View {
    let path: String
    let kind: TMDBImage.Kind
    let size: CGSize
    @State private var zoom = false

    var body: some View {
        RemoteImage(path: path, kind: kind, width: size.width, height: size.height, quality: .original(decodeScale: 1))
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom ? 1.1 : 1, anchor: .center)
            .clipped()
            .onAppear {
                guard !Motion.reduceMotion else { return }
                withAnimation(.linear(duration: 9)) { zoom = true }
            }
    }
}
