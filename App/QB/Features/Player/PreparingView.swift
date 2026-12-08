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
    let onRetry: () -> Void
    @State private var slide = 0
    @State private var logoIn = false
    /// تبديل المصدر fades in about 2 s after the screen opens, one second after the pill says which source loads
    /// (its space is kept from the start).
    @State private var changeShown = false
    /// QBB2-14: "مصدر ثاني" (skip the link being tried) shows after 15 s of preparing.
    @State private var skipShown = false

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

    /// QBB2-18: the title's art no longer cycles behind the first preparing (TryBox shows a black screen). Kept as
    /// a switch so it can come back in one place.
    static let artBehind = false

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
                    titleArt(width: min(geo.size.width * (landscape ? 0.46 : 0.76), 400), height: landscape ? 110 : 128)
                    if let line = Self.episodeLine(request) {
                        Text(line)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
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
                .animation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25), value: ended)

                VStack {
                    HStack {
                        // QBB2-18 (TryBox): a back chevron in the leading corner (right in Arabic).
                        PlayerRoundButton(icon: "chevron.backward", size: 40, label: L("رجوع")) { onClose() }
                            .accessibilityIdentifier("prepare.close")
                            .opacity(switching ? 0 : 1)
                            .allowsHitTesting(!switching)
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
            withAnimation(Motion.reduceMotion ? Motion.fade : Motion.expoOut(0.6)) { logoIn = true }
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
            } else if !list.isEmpty, Self.artBehind {
                let a = list[slide % list.count]
                KenBurnsImage(path: a.path, kind: a.kind, size: size)
                    .id("\(slide)-\(a.path)")
                    .transition(.opacity)
            }
            if switching {
                Color.black.opacity(0.38)
                RadialGradient(colors: [.clear, .black.opacity(0.9)], center: .center,
                               startRadius: min(size.width, size.height) * 0.25, endRadius: max(size.width, size.height) * 0.72)
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            } else {
                // QBB2-18 (TryBox): a plain black screen with a faint grey glow behind the logo - no picture behind,
                // so nothing soft or half-loaded ever shows while it prepares.
                RadialGradient(colors: [Color(white: 0.09), .black], center: .center,
                               startRadius: 0, endRadius: max(size.width, size.height) * 0.6)
            }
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
        // QBB2-19: his pick shows its seconds and speed too, so a slow link never looks frozen.
        return Self.line([L("جارٍ تحميل %@", Self.isolate("\(q) · \(t.addonName)")), player.attemptLive ?? ""])
    }

    /// QBB2-14: the step the preparing is at, in plain words: the add-ons answering, the links found, then the one
    /// being tried (its number, quality, add-on and kind). Empty for the first moment (the pill says "preparing").
    private var statusLine: String {
        if let s = player.attempt {
            let head = L("يجرب المصدر %@ من %@", "\(max(1, player.sourceNumber))", "\(max(player.sourceNumber, player.found))")
            if let note = player.attemptNote { return Self.line([head, note]) }
            let q = s.quality.map { $0 >= 2000 ? "4K" : "\($0)p" } ?? L("جودة غير معروفة")
            // QBB2-16: and how long it has been trying and how fast it reads, so it never looks frozen.
            return Self.line([head, Self.isolate(q), Self.isolate(s.addonName), Self.kind(s.url), player.attemptLive ?? ""])
        }
        guard player.phase == .searching || player.phase == .checking else { return "" }
        // QBB2-32: «أختار بنفسي»: nothing opens until he picks from the list.
        if player.waitingForPick {
            let head = L("اختر مصدر من القائمة")
            return player.found > 0 ? Self.line([head, L("لقى %@ رابط", "\(player.found)")]) : head
        }
        if player.measuringCount > 0 { return Self.line([L("يفحص %@ روابط…", "\(player.measuringCount)")]) }
        if player.addonsAsked > 0, player.answeredCount < player.addonsAsked {
            return L("يدوّر بالإضافات %@/%@", "\(player.answeredCount)", "\(player.addonsAsked)")
        }
        if player.found > 0 { return L("لقى %@ رابط", "\(player.found)") }
        return ""
    }

    /// "تورنت عبر Real-Debrid" for a torrent played through a debrid service, else "رابط مباشر".
    static func kind(_ url: URL) -> String {
        if LinkCheck.isMagnet(url) { return L("تورنت عبر %@", isolate(DebridStore.shared.active?.service.name ?? "Debrid")) }
        if LinkCheck.isTorrent(url) { return L("تورنت عبر %@", isolate(LinkCheck.debridService(of: url) ?? "Debrid")) }
        return L("رابط مباشر")
    }

    /// QBB2-16: a Latin part (an add-on's name, "1080p", "3.2 MB/s") kept whole inside the Arabic line (Unicode
    /// first-strong isolate), so the line never reorders into "من63" or pushes the numbers around.
    static func isolate(_ s: String) -> String { "\u{2068}" + s + "\u{2069}" }

    /// The parts joined with " · ", starting in the app's own direction (a right-to-left mark in Arabic).
    static func line(_ parts: [String]) -> String {
        let text = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return L10n.language == .arabic ? "\u{200F}" + text : text
    }

    private var progressBlock: some View {
        VStack(spacing: 12) {
            if switching || player.switchTarget != nil {
                // QBB2-13: the same loading line as when the film first opens (it only ever moves forward). The bar
                // used here before was driven by steps (0.1, 0.35, 1) and, mid-film, first shrank back from the full
                // width it had at the start, so it looked like it went backwards and forwards.
                LoadingLine(width: 176, height: 3, tint: Theme.red)
                    .accessibilityIdentifier("prepare.bar")
                if let line = targetLine {
                    Text(line)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.middle)
                        .environment(\.layoutDirection, L10n.language.direction)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        // QBB2-19: the capsule hugs the words (it was 420 pt wide whatever they said); the cap is
                        // around it, so long words end in "…" inside a capsule that never grows past 420 pt.
                        .background(SiteGlass(shape: Capsule()))
                        .frame(maxWidth: 420)
                        .transaction { $0.animation = nil }
                        .accessibilityIdentifier("prepare.target")
                }
            } else {
                LoadingLine(width: 176, height: 3, tint: Theme.red)
                SourcePill(number: player.sourceNumber, status: statusLine,
                           logo: player.attempt.map { ServiceLogo.addonLogo($0.addonID) } ?? nil,
                           letter: player.attempt.map { String($0.addonName.prefix(1)) })
            }
            // Always laid out (opacity only), so nothing above it shifts when it appears.
            HStack(spacing: 8) {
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
                .buttonStyle(FlatPressStyle(haptic: false))
                .opacity(changeShown && !switching ? 1 : 0)
                .allowsHitTesting(changeShown && !switching)
                .accessibilityHidden(!changeShown)
                .accessibilityIdentifier("prepare.changeSource")
                .task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    withAnimation(.easeOut(duration: 0.2)) { changeShown = true }
                }
                // QBB2-14: after 15 s, "مصدر ثاني" lets go of the link being tried and starts the next one (laid
                // out from the start too, opacity only).
                Button {
                    Haptics.press()
                    player.skipCurrentAttempt()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text(L("مصدر ثاني"))
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(SiteGlass(shape: Capsule()))
                    .contentShape(Capsule())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                // QBB2-16: dimmed while the link is being let go (the pill says "يتخطى…").
                .opacity(skipVisible ? (player.skipping ? 0.5 : 1) : 0)
                .allowsHitTesting(skipVisible)
                .accessibilityHidden(!skipVisible)
                .accessibilityIdentifier("prepare.nextSource")
            }
            .animation(.easeOut(duration: 0.2), value: skipVisible)
            .task {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                skipShown = true
            }
        }
    }

    private var skipVisible: Bool {
        skipShown && !switching && player.switchTarget == nil && player.phase == .checking && player.attempt != nil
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
        RemoteImage(path: path, kind: kind, width: size.width, height: size.height, quality: .original(decodeScale: 1.15))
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
/// opened now: 1, then 2...). Fixed height and a capped width (QBB2-16); nothing else moves.
private struct SourcePill: View {
    let number: Int
    /// QBB2-14: the step in words (add-ons, links found, the link being tried); empty = the old wording.
    var status: String = ""
    /// QBB2-16: the add-on of the link being tried (its logo before the words).
    var logo: URL? = nil
    var letter: String? = nil
    @State private var loading = false

    private var words: String {
        if !status.isEmpty { return status }
        return loading ? L("جارٍ التحميل من المصدر %@...", "\(max(1, number))") : L("جارٍ تجهيز البث...")
    }

    var body: some View {
        let reduce = Motion.reduceMotion
        HStack(spacing: 8) {
            TimelineView(.animation(paused: reduce)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let o = reduce ? 1 : 0.55 + 0.45 * (0.5 + 0.5 * sin(2 * .pi * t / 1.4))
                Circle().fill(Theme.red).frame(width: 6, height: 6).opacity(o)
            }
            .frame(width: 6, height: 6)
            if let letter { ServiceLogo(url: logo, letter: letter, size: 16) }
            // QBB2-16: one line that never leaves its capsule: the pill is at most 420 pt wide (less when the
            // screen gives less), the words shrink a little and then end in "…", in the app's own direction. The
            // words swap without animating the pill's size (the old width animation left the dot over the text).
            Text(words)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.middle)
                .layoutPriority(1)
                .environment(\.layoutDirection, L10n.language.direction)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        // QBB2-19: the capsule hugs its words ("مربع أطول من الكلام": it was always 420 pt wide, because the width
        // cap sat inside the background and a max-width frame takes all it is offered). Now the background is drawn
        // around the content and the 420 pt cap around that: short words, short capsule; long words end in "…" in
        // the middle on one line.
        .background(SiteGlass(shape: Capsule()))
        .frame(maxWidth: 420)
        .transaction { $0.animation = nil }
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            loading = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prepare.status")
        .accessibilityValue("\(max(1, number))")
    }
}
