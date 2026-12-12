import SwiftUI
import QBKit

/// QBB2-20 (build 47, his complaint "صفحة الاعدادات ماتفتح كاملة تتمط لفوق"): Settings is a real full-screen page,
/// presented with `.fullScreenCover` from QBApp (outside the language `.id`, so a language switch rebuilds the app
/// under it without closing it). The old hand-made sheet (an overlay in RootView with its own offset spring) placed
/// its top with `geo.safeAreaInsets.top + 10` inside a GeometryReader that already sat inside the safe area, so the
/// top inset was counted twice and the sheet stopped ~70 pt down with Home's header and chips showing above it, and
/// its header drag moved the whole sheet up and down with the finger. Now it opens full at once and never resizes:
/// the content only scrolls. Closing: the × (settings.close), escape, a swipe down on the title bar, or pulling the
/// list down past its top. The outside players page and the add-ons page open over it from here.
struct SettingsScreen: View {
    @EnvironmentObject private var app: AppState
    @State private var closing = false
    /// QBB2-21: how far the page follows his finger down from the title bar (1:1).
    @State private var drag: CGFloat = 0

    /// The add-ons page opened from Settings is presented by Settings itself (RootView can't present while this page
    /// is up); RootView keeps it for every other place (Details, the player).
    private var sources: Binding<Bool> {
        Binding(get: { app.showSources && app.showSettings }, set: { app.showSources = $0 })
    }

    var body: some View {
        ZStack {
            Theme.layer1.ignoresSafeArea()
            SettingsView(onClose: { close() },
                         dragHandle: AnyGesture(FlickDown.gesture(drag: $drag, onClose: { close() }).map { _ in () }),
                         onPullDown: { close() })
            if app.showPlayers {
                // The outside players list, opened from Settings, slides over it.
                ExternalPlayersPage()
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .animation(Motion.reduceMotion ? Motion.fade : Motion.Springs.modal, value: app.showPlayers)
        // QBB2-21: the page follows a drag on its title bar 1:1 and closes on a flick or a long pull (springs back
        // otherwise). The list itself never moves the page (its own pull past the top still closes it, as before).
        .flickDownPage(drag)
        .fullScreenCover(isPresented: sources) {
            SourcesScreen(store: app.addons)
                .environmentObject(app)
                .environment(\.layoutDirection, app.language.direction)
                .environment(\.locale, app.language.locale)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        app.showPlayers = false
        app.showSettings = false
    }
}

/// The panel's content: language and version.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var subtitles = SubtitlePrefs.shared
    let onClose: () -> Void
    /// QBB2-17: the drag that pulls the sheet down (on its header).
    var dragHandle: AnyGesture<Void>? = nil
    /// QBB2-20: the list was pulled well down past its top (closes the page).
    var onPullDown: (() -> Void)? = nil
    /// مسح السجل answers inside itself: one tap asks (the row says so for 3 s), a second clears, a check shows.
    @State private var clearStep: ClearStep = .idle
    @State private var clearReset: Task<Void, Never>?
    /// His finger is on the list (a pull past the top only closes the page then).
    @State private var pulling = false

    enum ClearStep: String { case idle, confirm, done }

    /// How far (pt, negative = above the top) the list must be pulled down to close the page.
    private static let pullToClose: CGFloat = -110

    /// Subtitle languages offered: Arabic, English, or none.
    private static let subtitleLanguages = ["ar", "en", "off"]

    private var subtitleLanguage: Binding<String> {
        Binding(get: { subtitles.settings.language }, set: { subtitles.settings.language = $0 })
    }

    @ObservedObject private var prefs = PlaybackPrefs.shared
    @AppStorage(CinemaCalibrationLayer.key) private var cinemaCalibration = false
    /// Redesign: the appearance choices (the whole app follows them live; see Appearance.swift).
    @AppStorage(AppearanceKeys.accent) private var accentRaw: String = AccentChoice.white.rawValue
    @AppStorage(AppearanceKeys.reduceGlass) private var reduceGlass: Bool = false
    @AppStorage(AppearanceKeys.font) private var fontRaw: String = FontChoice.bundled.rawValue

    private var fontChoice: Binding<FontChoice> {
        Binding(get: { FontChoice(rawValue: fontRaw) ?? .bundled }, set: { fontRaw = $0.rawValue })
    }

    /// QBB2-13: the new language is applied without animation (the whole app is rebuilt for it; inside the segment's
    /// animation every screen cross-faded, a visible hitch), and Settings stays open over the rebuilt app (QBB2-20: it
    /// is presented from outside the rebuilt part, so it never closes and reopens).
    private var languageChoice: Binding<AppLanguage> {
        Binding(get: { app.language }, set: { lang in
            guard lang != app.language else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { app.language = lang }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            // QBB2-17 (TryBox): the title and a × on the sheet's header; pulling the header down closes it.
            HStack(spacing: 8) {
                // Mix: the sheet title is title (28/700); the × a 36 pt circle.
                Text(L("الإعدادات")).font(Typo.title()).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                CircleButton(icon: "xmark", size: 36, solid: true) { onClose() }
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
                                Text(L("اللغة")).readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text)
                                Spacer(minLength: 0)
                            }
                            Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: languageChoice, idPrefix: "settings.lang")
                        }
                        .padding(16)
                    }
                    // Redesign: appearance - the accent colour, the typeface and the glass switch.
                    group(L("المظهر")) {
                        stackedRow(icon: "paintpalette", title: L("لون التطبيق"), detail: nil) {
                            AccentPicker(selection: $accentRaw)
                        }
                        divider
                        stackedRow(icon: "textformat", title: L("الخط"), detail: AppFont.bundledAvailable ? nil : L("خط mov غير متوفر، يُستخدم خط النظام.")) {
                            Segmented(options: FontChoice.allCases, title: { $0.title }, selection: fontChoice, idPrefix: "settings.font")
                        }
                        divider
                        VStack(alignment: .leading, spacing: 0) {
                            row(icon: "drop", title: L("تقليل الزجاج")) {
                                QSwitch(on: reduceGlass) { reduceGlass.toggle() }
                                    .accessibilityIdentifier("settings.reduceGlass")
                            }
                            Text(L("أسطح ثابتة بدل الزجاج الشفاف."))
                                .readingFont(12, weight: .semibold, relativeTo: .caption)
                                .foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 12)
                        }
                    }
                    card {
                        Button { app.showSources = true } label: {
                            HStack(spacing: 12) {
                                badge("puzzlepiece.extension.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("إضافاتي")).readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text)
                                    // Mix: meta in the third text level (it was red).
                                    Text(sourcesCount).font(Typo.secondary()).foregroundStyle(Theme.text3)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text3)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 68)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("settings.sources")
                    }
                    // QBB2-39: settings grouped by what they change (sources, audio, subtitles, player) instead of
                    // one long "التشغيل" card mixing everything.
                    group(L("المصادر")) {
                        // QBB2-32: how the first source is chosen. Automatic stays the default (the pick as before).
                        stackedRow(icon: "hand.tap", title: L("اختيار المصدر"), detail: sourceChoiceDetail) {
                            VStack(alignment: .leading, spacing: 10) {
                                Segmented(options: SourceChoiceMode.allCases, title: { Self.sourceChoiceTitle($0) },
                                          selection: $prefs.sourceChoice, idPrefix: "settings.sourceChoice")
                                if prefs.sourceChoice == .keyword {
                                    TextField("", text: $prefs.sourceWord,
                                              prompt: Text(L("مثلاً: 4K أو -CAM")).foregroundColor(Theme.text3))
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .submitLabel(.done)
                                        .padding(.horizontal, 12)
                                        .frame(height: 44)
                                        .background(Theme.Site.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .accessibilityIdentifier("settings.sourceWord")
                                }
                            }
                        }
                        divider
                        stackedRow(icon: "antenna.radiowaves.left.and.right", title: L("جودة البث"), detail: dataDetail) {
                            Segmented(options: DataProfile.allCases, title: { Self.dataTitle($0) }, selection: $prefs.data, idPrefix: "settings.data")
                        }
                        divider
                        // QBB2-30: real HDR / Dolby Vision first (off by default). Only MP4 / HLS sources can show it
                        // (MKV plays through VLC, which shows HDR as SDR), and only on a phone that shows HDR now.
                        VStack(alignment: .leading, spacing: 0) {
                            row(icon: "sun.max", title: L("HDR / Dolby أولاً")) {
                                QSwitch(on: prefs.hdrFirst) { prefs.hdrFirst.toggle() }
                                    .accessibilityIdentifier("settings.hdrFirst")
                            }
                            Text(HDRSupport.eligible
                                 ? L("يقدّم مصادر HDR. ملفات MKV تبقى عادية.")
                                 : L("جوالك ما يعرض HDR الحين."))
                                .readingFont(12, weight: .semibold, relativeTo: .caption)
                                .foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 12)
                        }
                        divider
                        row(icon: "eye.slash", title: L("إخفاء روابط التورنت")) {
                            QSwitch(on: prefs.hideTorrent) { prefs.hideTorrent.toggle() }
                                .accessibilityIdentifier("settings.hideTorrent")
                        }
                    }
                    group(L("الصوت")) {
                        stackedRow(icon: "speaker.wave.2", title: L("لغة الصوت"), detail: L("الأصلي = لغة العمل نفسه.")) {
                            Segmented(options: AudioPreference.allCases, title: { Self.audioTitle($0) }, selection: $prefs.audio, idPrefix: "settings.audio")
                        }
                        divider
                        row(icon: "person.wave.2", title: L("شغّل المدبلج العربي أول")) {
                            QSwitch(on: prefs.arabicDubFirst) { prefs.arabicDubFirst.toggle() }
                                .accessibilityIdentifier("settings.arabicDubFirst")
                        }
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
                    group(L("المشغّل")) {
                        Button { app.showPlayers = true } label: {
                            row(icon: "play.rectangle", title: L("تطبيق التشغيل")) {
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
                        divider
                        row(icon: "forward.end", title: L("تخطي المقدمة تلقائياً")) {
                            QSwitch(on: prefs.autoSkipIntro) { prefs.autoSkipIntro.toggle() }
                                .accessibilityIdentifier("settings.autoSkipIntro")
                        }
                        divider
                        // QBB2-31: the content-advisory card when a film first plays (on by default).
                        row(icon: "exclamationmark.shield", title: L("التصنيف العمري عند البداية")) {
                            QSwitch(on: prefs.startAdvisory) { prefs.startAdvisory.toggle() }
                                .accessibilityIdentifier("settings.startAdvisory")
                        }
                        divider
                        // QBB2-27 (item 94): a warm tint and a slight dim over the picture for a dark room.
                        row(icon: "moon.stars", title: L("تعديل الألوان الليلي")) {
                            QSwitch(on: cinemaCalibration) { cinemaCalibration.toggle() }
                                .accessibilityIdentifier("settings.cinemaCalibration")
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
            // QBB2-20: pulling the list down well past its top closes the page (like a sheet); it never moves or
            // resizes the page itself.
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < Self.pullToClose
            } action: { _, pulled in
                // Only his own pull (finger down), never the bounce after a fast fling to the top.
                if pulled && pulling { onPullDown?() }
            }
            .onScrollPhaseChange { _, p in pulling = p == .interacting }
        }
        .frame(maxWidth: .infinity)
        .screenID("settings.sheet")
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: Theme.hair)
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

    /// Mix: one grouped list (Infuse look) - the near-black surface, radius l (22), a hairline edge.
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .oledSurface(Theme.Radius.l)
    }

    /// Mix (settings.png): a white icon on a small dark tile (s2, 8 pt corners) - black and white; it was a red icon
    /// on a red wash.
    private func badge(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(width: 32, height: 32)
            .background(Theme.control2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }

    /// The app's card at the top (TryBox has a profile here; the app has no accounts, so it shows the app and says
    /// that everything stays on the phone).
    private var profileCard: some View {
        card {
            HStack(spacing: 12) {
                // Mix: black and white - the black mark on a white tile (it was on red).
                QLogoMark(progress: 1, color: .black, size: 32)
                    .frame(width: 56, height: 56)
                    .background(Color.white, in: Squircle.shape(56))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "mov").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.text)
                    Text(L("صندوقك وسجلك محفوظة على جهازك")).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.profile")
    }

    private var dataDetail: String {
        L("%@ بالساعة", prefs.data.perHour)
    }

    static func dataTitle(_ d: DataProfile) -> String {
        switch d {
        case .best: return L("أعلى جودة")
        case .balanced: return L("متوازن")
        case .saver: return L("توفير")
        }
    }

    /// QBB2-32: the names of «اختيار المصدر»'s three ways.
    static func sourceChoiceTitle(_ m: SourceChoiceMode) -> String {
        switch m {
        case .automatic: return L("تلقائي")
        case .manual: return L("أختار بنفسي")
        case .keyword: return L("فضّل كلمة")
        }
    }

    private var sourceChoiceDetail: String {
        switch prefs.sourceChoice {
        case .automatic: return L("يختار أسرع مصدر يشتغل.")
        case .manual: return L("تختار المصدر بنفسك.")
        case .keyword: return L("يشغّل أول مصدر فيه كلمتك. «-CAM» تستبعد.")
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
                Text(title).readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            control()
            if let detail {
                Text(detail).readingFont(12, weight: .semibold, relativeTo: .caption).foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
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
            Text(title).readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 60)
    }
}

/// Redesign: the accent colour swatches (Settings > المظهر). The chosen one carries a check mark in its own
/// "on" colour; a tap applies it to the whole app at once.
private struct AccentPicker: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 12) {
            ForEach(AccentChoice.allCases) { choice in
                let on: Bool = selection == choice.rawValue
                Button {
                    guard !on else { return }
                    Haptics.tick()
                    withAnimation(Motion.control) { selection = choice.rawValue }
                } label: {
                    ZStack {
                        Circle().fill(choice.color)
                        if on {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(choice.onColor)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(Color.white.opacity(on ? 0.9 : 0.16), lineWidth: on ? 2 : 1).padding(-4))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .accessibilityLabel(choice.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("settings.accent.\(choice.rawValue)")
            }
            Spacer(minLength: 0)
        }
    }
}
