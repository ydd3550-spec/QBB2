import SwiftUI
import UIKit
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
    /// "تنزيل": pick a file of this title to download (item 11, shown clearly on this screen).
    let onDownload: () -> Void
    let onRetry: () -> Void
    @State private var slide = 0
    @State private var logoIn = false
    /// تبديل المصدر fades in about 2 s after the screen opens, one second after the pill says which source loads
    /// (its space is kept from the start).
    @State private var changeShown = false

    private var details: MediaDetails? { request.details }
    /// Mid-film switch (item 14b): the film's own picture, a clear bar, and the source being opened.
    private var switching: Bool { player.phase == .switching }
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
                            .opacity(switching ? 0 : 1)
                            .allowsHitTesting(!switching)
                        Spacer()
                        if !switching && player.phase != .noAddons {
                            Button {
                                Haptics.press()
                                onDownload()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 15, weight: .bold))
                                    Text(L("تنزيل")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(FlatPressStyle())
                            .accessibilityIdentifier("prepare.download")
                        }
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
            if switching, let frame = player.filmFrame {
                // The film's own picture, slowly moving (Ken Burns), so he sees the film he was watching.
                KenBurnsFrame(image: frame, size: size)
                    .transition(.opacity)
            } else if !list.isEmpty {
                let a = list[slide % list.count]
                KenBurnsImage(path: a.path, kind: a.kind, size: size)
                    .id("\(slide)-\(a.path)")
                    .transition(.opacity)
            }
            Color.black.opacity(switching ? 0.38 : 0.52)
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

    // MARK: progress: the loading line, and under it one quiet glass pill saying which source is loading

    private var targetLine: String? {
        guard let t = player.switchTarget else { return nil }
        let q = t.qualityLabel ?? L("جودة غير معروفة")
        return L("جارٍ تحميل %@", "\(q) · \(t.addonName)")
    }

    private var progressBlock: some View {
        VStack(spacing: 12) {
            if switching || player.switchTarget != nil {
                // A clear bar that fills as the new source opens, and which source it is.
                ZStack(alignment: .leading) {
                    Capsule().fill(LoadingLine.track).frame(width: 220, height: 4)
                    Capsule().fill(Color.white).frame(width: max(8, 220 * player.progress), height: 4)
                        .animation(Motion.smoothOut(0.5), value: player.progress)
                }
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("prepare.bar")
                if let line = targetLine {
                    Text(line)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(SiteGlass(shape: Capsule()))
                        .accessibilityIdentifier("prepare.target")
                }
            } else {
                LoadingLine(width: 176)
                SourcePill(number: player.sourceNumber)
            }
            // Always laid out (opacity only), so nothing above it shifts when it appears.
            Button {
                Haptics.press()
                onOtherSource()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                    Text(L("تبديل المصدر"))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(SiteGlass(shape: Capsule()))
                .contentShape(Capsule())
            }
            .buttonStyle(FlatPressStyle())
            .opacity(changeShown && !switching ? 1 : 0)
            .allowsHitTesting(changeShown && !switching)
            .accessibilityHidden(!changeShown)
            .accessibilityIdentifier("prepare.changeSource")
            .task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                withAnimation(.easeInOut(duration: 0.45)) { changeShown = true }
            }
        }
    }

    // MARK: calm ending when nothing can play

    /// Every source was already tried quietly before this shows. No can't-play words, ever (as on the website): only
    /// the way on. The X at the top goes back to the title's page.
    private var message: some View {
        messageBody
    }

    private var messageBody: some View {
        let layout = player.phase == .noMatch ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            switch player.phase {
            case .noAddons:
                PrimaryButton(title: L("أضف مصدر"), icon: "plus", height: 44) { onSources() }
                    .frame(width: 170)
                    .accessibilityIdentifier("prepare.addSource")
            case .noMatch:
                // No add-on of his has this title (item 39): one plain line, then the way on.
                Text(L("لا توجد مصادر لهذا العنوان في إضافاتك"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("prepare.noSources")
                SecondaryButton(title: L("تبديل المصدر"), height: 44) { onSources() }
                    .frame(width: 170)
                    .lineLimit(1)
                    .accessibilityIdentifier("prepare.sources")
                PrimaryButton(title: L("رجوع"), height: 44) { onClose() }
                    .frame(width: 170)
                    .lineLimit(1)
                    .accessibilityIdentifier("prepare.back")
            default:
                PrimaryButton(title: L("مصدر ثاني"), height: 44) { onOtherSource() }
                    .frame(width: 180)
                    .accessibilityIdentifier("prepare.otherSource")
            }
        }
        .padding(.top, 8)
        .screenID("prepare.message")
    }
}

/// The film's own frame with a slow zoom (the switching screen).
private struct KenBurnsFrame: View {
    let image: UIImage
    let size: CGSize
    @State private var zoom = false

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom ? 1.08 : 1, anchor: .center)
            .clipped()
            .onAppear {
                guard !Motion.reduceMotion else { return }
                withAnimation(.linear(duration: 8)) { zoom = true }
            }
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

/// A dark glass capsule with a small white dot that breathes gently (Reduce Motion: still). At open it says
/// "جارٍ تجهيز البث..."; after about 1 s the words cross-fade to "جارٍ التحميل من المصدر N..." (N = the source being
/// opened now: 1, then 2...). Fixed height; its width eases to the new words, nothing else moves.
private struct SourcePill: View {
    let number: Int
    @State private var loading = false

    private var words: String {
        loading ? L("جارٍ التحميل من المصدر %@...", "\(max(1, number))") : L("جارٍ تجهيز البث...")
    }

    var body: some View {
        let reduce = Motion.reduceMotion
        HStack(spacing: 8) {
            TimelineView(.animation(paused: reduce)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let o = reduce ? 1 : 0.55 + 0.45 * (0.5 + 0.5 * sin(2 * .pi * t / 1.4))
                Circle().fill(Color.white).frame(width: 6, height: 6).opacity(o)
            }
            .frame(width: 6, height: 6)
            Text(words)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(SiteGlass(shape: Capsule()))
        .animation(.easeInOut(duration: 0.35), value: words)
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            loading = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prepare.status")
        .accessibilityValue("\(max(1, number))")
    }
}
