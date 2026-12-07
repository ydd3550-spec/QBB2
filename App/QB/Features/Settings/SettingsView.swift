import SwiftUI
import QBKit

/// Settings: its own page (QBB2-10 item 30), opened from the gear on Home. It slides in from the side like any page
/// and has a back chevron; a swipe from the edge also goes back. Same groups as old QB's settings page, in the new
/// look: language, playback (data use, sound language, the player), subtitles (language, always sync), sources (his
/// add-ons and the suggested ones), history, version.
struct SettingsPanel: View {
    @EnvironmentObject private var app: AppState
    /// QBB2-13: the language just changed (the whole app is rebuilt for it): the panel is back at once, already
    /// open, instead of sliding in again (like RootView.didLaunch for the launch animation).
    static var reopenInstantly = false
    @State private var shown = SettingsPanel.reopenInstantly
    @State private var drag: CGFloat = 0
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        GeometryReader { geo in
            SettingsView { close() }
                .frame(width: geo.size.width, height: geo.size.height)
                .background(Theme.bg.ignoresSafeArea())
                .offset(x: Motion.reduceMotion ? 0 : (shown ? drag : geo.size.width) * (direction == .rightToLeft ? -1 : 1))
                .opacity(Motion.reduceMotion && !shown ? 0 : 1)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in
                            let x = direction == .rightToLeft ? -v.translation.width : v.translation.width
                            if v.startLocation.x < 40 || v.startLocation.x > geo.size.width - 40 || drag > 0 { drag = max(0, x) }
                        }
                        .onEnded { v in
                            let x = direction == .rightToLeft ? -v.predictedEndTranslation.width : v.predictedEndTranslation.width
                            // QBB2-14 (feel): the finger's speed toward the edge carries into the motion that follows.
                            let speed = direction == .rightToLeft ? -v.velocity.width : v.velocity.width
                            if drag > 90 || (drag > 0 && x > 240) {
                                close(velocity: speed, remaining: geo.size.width - drag)
                            } else {
                                let back = FlingMotion.relativeVelocity(-Double(speed), distance: Double(drag))
                                withAnimation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(Self.settle, initialVelocity: back)) { drag = 0 }
                            }
                        }
                )
        }
        .ignoresSafeArea(.keyboard)
        .onAppear {
            if SettingsPanel.reopenInstantly {
                SettingsPanel.reopenInstantly = false
                shown = true
                return
            }
            // QBB2-14 (feel): a no-bounce spring (same pace): an edge swipe that catches it mid-way takes over smoothly.
            withAnimation(Motion.reduceMotion ? Motion.fade : .spring(duration: 0.32, bounce: 0)) { shown = true }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private static let settle = Spring(duration: 0.28, bounce: 0)

    /// `velocity`: the finger's speed toward the edge at release (0 from the back button or escape); `remaining`:
    /// how far the page still has to go.
    private func close(velocity: CGFloat = 0, remaining: CGFloat = 0) {
        let v = FlingMotion.relativeVelocity(Double(max(0, velocity)), distance: Double(remaining))
        withAnimation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(Self.settle, initialVelocity: v),
                      completionCriteria: .logicallyComplete) {
            shown = false
            drag = 0
        } completion: {
            app.showSettings = false
        }
    }
}

/// The panel's content: language and version.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var subtitles = SubtitlePrefs.shared
    let onClose: () -> Void
    /// مسح السجل answers inside itself: one tap asks (the row says so for 3 s), a second clears, a check shows.
    @State private var clearStep: ClearStep = .idle
    @State private var clearReset: Task<Void, Never>?

    enum ClearStep: String { case idle, confirm, done }

    /// Subtitle languages offered: Arabic, English, or none.
    private static let subtitleLanguages = ["ar", "en", "off"]

    private var subtitleLanguage: Binding<String> {
        Binding(get: { subtitles.settings.language }, set: { subtitles.settings.language = $0 })
    }

    @ObservedObject private var prefs = PlaybackPrefs.shared

    /// QBB2-13: the new language is applied without animation (the whole app is rebuilt for it; inside the segment's
    /// animation every screen cross-faded, a visible hitch), and Settings stays open over the rebuilt app.
    private var languageChoice: Binding<AppLanguage> {
        Binding(get: { app.language }, set: { lang in
            guard lang != app.language else { return }
            SettingsPanel.reopenInstantly = true
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { app.language = lang }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                CircleButton(icon: "chevron.backward", size: 36, solid: true) { onClose() }
                    .accessibilityLabel(L("رجوع"))
                    .accessibilityIdentifier("settings.close")
                Text(L("الإعدادات")).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
            }
            .padding(.horizontal, Theme.pad - 4)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 22) {
                    group(L("عام")) {
                        row(icon: "globe", title: L("اللغة")) {
                            Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: languageChoice, idPrefix: "settings.lang")
                                .frame(width: 180)
                        }
                    }
                    group(L("التشغيل")) {
                        stackedRow(icon: "antenna.radiowaves.left.and.right", title: L("استهلاك البيانات"), detail: dataDetail) {
                            Segmented(options: DataProfile.allCases, title: { Self.dataTitle($0) }, selection: $prefs.data, idPrefix: "settings.data")
                        }
                        divider
                        stackedRow(icon: "speaker.wave.2", title: L("لغة الصوت"), detail: L("الأصلي هو لغة العمل نفسه. المدبلج يظهر إذا كان عند إضافاتك.")) {
                            Segmented(options: AudioPreference.allCases, title: { Self.audioTitle($0) }, selection: $prefs.audio, idPrefix: "settings.audio")
                        }
                        divider
                        row(icon: "person.wave.2", title: L("شغّل المدبلج العربي أول")) {
                            QSwitch(on: prefs.arabicDubFirst) { prefs.arabicDubFirst.toggle() }
                                .accessibilityIdentifier("settings.arabicDubFirst")
                        }
                        divider
                        row(icon: "eye.slash", title: L("إخفاء روابط التورنت")) {
                            QSwitch(on: prefs.hideTorrent) { prefs.hideTorrent.toggle() }
                                .accessibilityIdentifier("settings.hideTorrent")
                        }
                        divider
                        row(icon: "forward.end", title: L("تخطي المقدمة تلقائياً")) {
                            QSwitch(on: prefs.autoSkipIntro) { prefs.autoSkipIntro.toggle() }
                                .accessibilityIdentifier("settings.autoSkipIntro")
                        }
                        divider
                        Button { app.showPlayers = true } label: {
                            row(icon: "play.rectangle", title: L("المشغّل")) {
                                HStack(spacing: 8) {
                                    Text(ExternalPlayers.name(prefs.externalPlayer))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.text2)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.forward")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("settings.player")
                    }
                    group(L("الترجمة")) {
                        stackedRow(icon: "captions.bubble", title: L("لغة الترجمة"), detail: nil) {
                            Segmented(options: Self.subtitleLanguages, title: { Self.languageTitle($0) }, selection: subtitleLanguage,
                                      idPrefix: "settings.subLang")
                        }
                        divider
                        row(icon: "waveform", title: L("مزامنة الترجمة تلقائيًا دائمًا")) {
                            QSwitch(on: prefs.autoSync) { prefs.autoSync.toggle() }
                                .accessibilityIdentifier("settings.autoSync")
                        }
                    }
                    group(L("المصادر")) {
                        Button { app.showSources = true } label: {
                            row(icon: "puzzlepiece.extension", title: L("إضافاتي")) {
                                HStack(spacing: 8) {
                                    Text(sourcesCount)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.text2)
                                    Image(systemName: "chevron.forward")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("settings.sources")
                    }
                    group(L("السجل")) {
                        clearHistoryRow
                        divider
                        row(icon: "info.circle", title: L("الإصدار")) {
                            Text(Services.version)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    HStack(spacing: 6) {
                        Image("Logo").resizable().interpolation(.high).scaledToFit().frame(width: 16, height: 16)
                        Text(L("بيانات الأعمال من TMDB")).font(Typo.caption()).foregroundStyle(Theme.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, Theme.pad)
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity)
        .screenID("settings.sheet")
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 14)
    }

    private func group<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        }
    }

    private var dataDetail: String {
        L("تقريبًا %@ لكل ساعة.", prefs.data.perHour)
    }

    static func dataTitle(_ d: DataProfile) -> String {
        switch d {
        case .best: return L("أعلى جودة")
        case .balanced: return L("متوازن")
        case .saver: return L("توفير")
        }
    }

    static func audioTitle(_ a: AudioPreference) -> String {
        switch a {
        case .original: return L("الأصلي")
        case .arabic: return L("عربي")
        case .turkish: return L("تركي")
        }
    }

    /// A title over a full-width control, with a short line under it.
    private func stackedRow<C: View>(icon: String, title: String, detail: String?, @ViewBuilder control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
                Text(title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            control()
            if let detail {
                Text(detail).readingFont(12, weight: .semibold, relativeTo: .caption).foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func languageTitle(_ code: String) -> String {
        switch code {
        case "ar": return L("عربي")
        case "en": return L("إنجليزي")
        default: return L("بدون")
        }
    }

    /// Clears what he watched (متابعة المشاهدة, شاهدته مؤخرًا and every saved position). Downloads and قائمتك stay.
    private var clearHistoryRow: some View {
        Button {
            switch clearStep {
            case .idle:
                Haptics.press()
                withAnimation(Motion.fade) { clearStep = .confirm }
                scheduleClearReset(after: 3)
            case .confirm:
                Haptics.success()
                HistoryStore.shared.clear()
                withAnimation(Motion.fade) { clearStep = .done }
                scheduleClearReset(after: 1.6)
            case .done:
                break
            }
        } label: {
            row(icon: "clock.arrow.circlepath", title: L("مسح السجل")) {
                ZStack(alignment: .trailing) {
                    Text(L("اضغط مرة ثانية للمسح"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text2)
                        .opacity(clearStep == .confirm ? 1 : 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.white)
                        .opacity(clearStep == .done ? 1 : 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white)
                        .opacity(clearStep == .idle ? 1 : 0)
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("settings.clearHistory")
        .accessibilityValue(clearStep.rawValue)
    }

    private func scheduleClearReset(after seconds: Double) {
        clearReset?.cancel()
        clearReset = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { clearStep = .idle }
        }
    }

    /// "2" when he has add-ons, "لا يوجد" when none.
    private var sourcesCount: String {
        let n = app.addons.items.count
        return n == 0 ? L("لا يوجد") : "\(n)"
    }

    private func row<Trailing: View>(icon: String, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.12), in: Circle())
            // Never wider than the card (QBB2-11 item 2: a fixed-width title in English made a row wider than the
            // screen, so the whole page was pushed off both edges). Long titles shrink a little, then end with "…".
            Text(title).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 60)
    }
}
