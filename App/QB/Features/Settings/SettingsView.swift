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

    var body: some View {
        GeometryReader { geo in
            let gap = geo.safeAreaInsets.top + 10
            // QBB2-19: the start position never depends on a not-yet-laid-out frame (a 0 height there left the sheet
            // stopped part-way up); it starts a full screen below and always ends fully open.
            let travel = max(geo.size.height + geo.safeAreaInsets.bottom, UIScreen.main.bounds.height)
            ZStack(alignment: .top) {
                // QBB2-17 (TryBox): Settings is a sheet over a dimmed page; a tap above it closes it.
                Color.black.opacity(shown ? 0.5 * (1.0 - min(1.0, Double(drag) / 400.0)) : 0.0)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                SettingsView(onClose: { close() }, dragHandle: AnyGesture(sheetDrag(height: travel).map { _ in () }))
                    .frame(width: geo.size.width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    // QBB2-20: the sheet runs to the very bottom edge of the screen, under the home indicator (it
                    // stopped at the safe area and Home's rows showed below it). Its list still keeps clear of the
                    // home indicator by itself (a scroll view insets its content by the safe area it overlaps).
                    .padding(.bottom, -geo.safeAreaInsets.bottom)
                    // QBB2-19 (Liquid Glass UI Dialog): a pane of dark glass on iOS 26 (solid before). QBB2-20: all but
                    // opaque, so nothing of Home reads through it.
                    .background { SheetGlass(solid: Theme.layer1) }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.sheetTopRadius, topTrailingRadius: Theme.sheetTopRadius,
                                                      style: .continuous))
                    .overlay(alignment: .top) {
                        Capsule().fill(Color.white.opacity(0.35)).frame(width: 36, height: 5).padding(.top, 6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .padding(.top, gap)
                    .offset(y: Motion.reduceMotion ? 0 : (shown ? drag : travel))
                    .opacity(Motion.reduceMotion && !shown ? 0 : 1)
            }
        }
        .ignoresSafeArea(.keyboard)
        .onAppear {
            if SettingsPanel.reopenInstantly {
                SettingsPanel.reopenInstantly = false
                shown = true
                return
            }
            // QBB2-14 (feel): a no-bounce spring (same pace): a drag that catches it mid-way takes over smoothly.
            withAnimation(Motion.reduceMotion ? Motion.fade : .spring(duration: 0.34, bounce: 0)) { shown = true }
        }
        .task {
            // QBB2-19: if the opening animation was interrupted, the sheet still ends fully open.
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !shown { withAnimation(.spring(duration: 0.25, bounce: 0)) { shown = true } }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    /// Pulling the sheet's header down follows the finger; far or fast enough closes it.
    private func sheetDrag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in drag = max(0, v.translation.height) }
            .onEnded { v in
                if drag > 120 || (drag > 0 && v.predictedEndTranslation.height > 300) {
                    close(velocity: v.velocity.height, remaining: height - drag)
                } else {
                    let back = FlingMotion.relativeVelocity(-Double(v.velocity.height), distance: Double(drag))
                    withAnimation(Motion.reduceMotion ? Motion.fade : .interpolatingSpring(Self.settle, initialVelocity: back)) { drag = 0 }
                }
            }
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
    /// QBB2-17: the drag that pulls the sheet down (on its header).
    var dragHandle: AnyGesture<Void>? = nil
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
            // QBB2-17 (TryBox): the title and a × on the sheet's header; pulling the header down closes it.
            HStack(spacing: 8) {
                Text(L("الإعدادات")).font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.text)
                Spacer()
                CircleButton(icon: "xmark", size: 32, solid: true) { onClose() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("settings.close")
            }
            .padding(.horizontal, Theme.pad - 4)
            .padding(.top, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .contentShape(Rectangle())
            .gesture(dragHandle ?? AnyGesture(DragGesture(minimumDistance: 1000).map { _ in () }))
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    profileCard
                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                badge("globe")
                                Text(L("اللغة")).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                                Spacer(minLength: 0)
                            }
                            Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: languageChoice, idPrefix: "settings.lang")
                        }
                        .padding(14)
                    }
                    card {
                        Button { app.showSources = true } label: {
                            HStack(spacing: 12) {
                                badge("puzzlepiece.extension.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("إضافاتي")).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                                    Text(sourcesCount).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text3)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 68)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("settings.sources")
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
                    group(L("السجل")) {
                        clearHistoryRow
                        divider
                        row(icon: "info.circle", title: L("الإصدار")) {
                            // TryBox: the version in monospace on a small dark pill.
                            Text(Services.version)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(Theme.control2, in: Capsule())
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    // QBB2-20: the "بيانات الأعمال من TMDB" footer line and its icon are gone (his request); only
                    // the breathing room under the last card stays.
                    Color.clear.frame(height: 24)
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
        Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.horizontal, 14)
    }

    private func group<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 4)
            card { VStack(spacing: 0) { content() } }
        }
    }

    /// QBB2-17: one dark rounded card (TryBox's settings blocks).
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
    }

    /// QBB2-19 (TryBox): a red icon on a small round dark-red wash.
    private func badge(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.red)
            .frame(width: 32, height: 32)
            .background(Theme.redWash, in: Circle())
    }

    /// The app's card at the top (TryBox has a profile here; the app has no accounts, so it shows the app and says
    /// that everything stays on the phone).
    private var profileCard: some View {
        card {
            HStack(spacing: 12) {
                QLogoMark(progress: 1, size: 32)
                    .frame(width: 56, height: 56)
                    .background(Theme.red, in: Squircle.shape(56))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "mov").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.text)
                    Text(L("صندوقك وسجلك محفوظة على جهازك")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.profile")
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
                badge(icon)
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
                        .opacity(clearStep == .confirm && !GlassMotion.hasGlass ? 1 : 0)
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
        // QBB2-19 (Liquid Glass UI Slide to Confirm): on iOS 26 the asking step shows a slide-to-clear track at the
        // row's end - drag the glass thumb to the end to clear (a second tap on the row still clears too).
        .overlay(alignment: .trailing) {
            if clearStep == .confirm && GlassMotion.hasGlass {
                SlideToConfirm(title: L("اسحب للمسح"), id: "settings.clearHistory.slide") {
                    HistoryStore.shared.clear()
                    withAnimation(Motion.fade) { clearStep = .done }
                    scheduleClearReset(after: 1.6)
                }
                .padding(.trailing, 14)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
            }
        }
    }

    private func scheduleClearReset(after seconds: Double) {
        clearReset?.cancel()
        clearReset = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { clearStep = .idle }
        }
    }

    /// "N مفعّلة من M" when he has add-ons, "لا يوجد" when none.
    private var sourcesCount: String {
        let n = app.addons.items.count
        return n == 0 ? L("لا يوجد") : L("%@ مفعّلة من %@", "\(app.addons.enabled.count)", "\(n)")
    }

    private func row<Trailing: View>(icon: String, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            badge(icon)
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
