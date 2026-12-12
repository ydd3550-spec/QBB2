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
            PageGlow()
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

/// The settings page (redesign stage 2): one scrolling page of Pear-style glass groups, ordered from who he is to how
/// it looks, how it plays, what it plays from, and what it keeps:
///
/// 1. Profile card (the app, everything kept on the phone) and Trakt (opens إضافاتي at its card).
/// 2. عام: the language.
/// 3. المظهر: accent colour, typeface, reduce glass.
/// 4. التشغيل: the player app, streaming quality, HDR first, skip intros, age rating at start, night colours.
/// 5. الصوت: audio language, Arabic dub first.
/// 6. الترجمة: subtitle language, auto-sync, subtitle services (opens إضافاتي at their card).
/// 7. المصادر والإضافات: إضافاتي, debrid services (opens إضافاتي at their card), source choice, hide torrents.
/// 8. التخزين والسجل: what the downloads take (read only), clear history.
/// 9. حول: the version.
///
/// Every setting and every way out it had before is still here, with the same identifiers (UI tests); only the
/// order, the grouping and the look changed. Nothing new is stored.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var subtitles = SubtitlePrefs.shared
    @ObservedObject private var trakt = TraktStore.shared
    @ObservedObject private var debrid = DebridStore.shared
    @ObservedObject private var subtitleServices = SubtitleProviderStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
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

    /// Trakt is offered on the main profile only (QBB2-28), never in Kids.
    private var traktShown: Bool { TraktStore.profileAllowed && !ProfileManager.shared.isKids }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.Space.s3) {
                    accountSection
                    generalSection
                    appearanceSection
                    playbackSection
                    audioSection
                    subtitleSection
                    sourcesSection
                    storageSection
                    aboutSection
                    // QBB2-20: the "بيانات الأعمال من TMDB" footer line and its icon are gone (his request); only
                    // the breathing room under the last card stays.
                    Color.clear.frame(height: Theme.Space.s3)
                }
                .padding(.horizontal, Theme.pad)
                .padding(.top, Theme.Space.s1)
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

    // MARK: header

    /// QBB2-17 (TryBox): the title and a × on the sheet's header; pulling the header down closes it.
    private var header: some View {
        HStack(spacing: Theme.Space.s1) {
            Text(L("الإعدادات"))
                .typeStyle(.title)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            CircleButton(icon: "xmark", size: Theme.headerIcon, solid: true) { onClose() }
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("settings.close")
        }
        .padding(.horizontal, Theme.pad - 4)
        .padding(.top, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 64)
        .contentShape(Rectangle())
        .gesture(dragHandle ?? AnyGesture(DragGesture(minimumDistance: 1000).map { _ in () }))
    }

    // MARK: 1. profile and account

    @ViewBuilder
    private var accountSection: some View {
        VStack(spacing: Theme.Space.s1h) {
            profileCard
            if traktShown {
                GlassGroup {
                    Button { openSources(.trakt) } label: {
                        ListRow(icon: "arrow.triangle.2.circlepath", title: L("مزامنة Trakt"), subtitle: traktStatus.text) {
                            HStack(spacing: Theme.Space.s1) {
                                if traktStatus.on {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .accessibilityHidden(true)
                                }
                                ListDisclosure()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("settings.trakt")
                }
            }
        }
    }

    /// The app's card at the top (the app has no accounts, so it shows the app and says that everything stays on the
    /// phone). Pear's "View profile" card: a large mark, the name, one quiet line.
    private var profileCard: some View {
        HStack(spacing: Theme.Space.s2) {
            QLogoMark(progress: 1, color: Theme.onAccent, size: 34)
                .frame(width: 60, height: 60)
                .background(Theme.accent, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "mov")
                    .typeStyle(.title2)
                    .foregroundStyle(Theme.text)
                Text(L("صندوقك وسجلك محفوظة على جهازك"))
                    .readingFont(13, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.profile")
    }

    private var traktStatus: (text: String, on: Bool) {
        switch trakt.status {
        case .connected: return (L("متصل"), true)
        case .waiting: return (L("بانتظار التفعيل"), false)
        case .off: return (L("غير متصل"), false)
        }
    }

    // MARK: 2. general

    private var generalSection: some View {
        GlassGroup(title: L("عام"), icon: "gearshape") {
            StackedListRow(icon: "globe", title: L("اللغة")) {
                Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: languageChoice, idPrefix: "settings.lang")
            }
        }
    }

    // MARK: 3. appearance (stage 1)

    private var appearanceSection: some View {
        GlassGroup(title: L("المظهر"), icon: "paintbrush") {
            StackedListRow(icon: "paintpalette", title: L("لون التطبيق")) {
                AccentPicker(selection: $accentRaw)
            }
            ListDivider()
            StackedListRow(icon: "textformat", title: L("الخط"),
                           detail: AppFont.bundledAvailable ? nil : L("خط mov غير متوفر، يُستخدم خط النظام.")) {
                Segmented(options: FontChoice.allCases, title: { $0.title }, selection: fontChoice, idPrefix: "settings.font")
            }
            ListDivider()
            ListRow(icon: "drop", title: L("تقليل الزجاج"), subtitle: L("أسطح ثابتة بدل الزجاج الشفاف.")) {
                QSwitch(on: reduceGlass) { reduceGlass.toggle() }
                    .accessibilityIdentifier("settings.reduceGlass")
            }
        }
    }

    // MARK: 4. playback

    private var playbackSection: some View {
        GlassGroup(title: L("التشغيل"), icon: "play.rectangle") {
            Button { app.showPlayers = true } label: {
                ListRow(icon: "play.rectangle.on.rectangle", title: L("تطبيق التشغيل")) {
                    ListDisclosure(value: ExternalPlayers.name(prefs.externalPlayer))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("settings.player")
            ListDivider()
            StackedListRow(icon: "antenna.radiowaves.left.and.right", title: L("جودة البث"), detail: dataDetail) {
                Segmented(options: DataProfile.allCases, title: { Self.dataTitle($0) }, selection: $prefs.data, idPrefix: "settings.data")
            }
            ListDivider()
            // QBB2-30: real HDR / Dolby Vision first (off by default). Only MP4 / HLS sources can show it (MKV plays
            // through VLC, which shows HDR as SDR), and only on a phone that shows HDR now.
            ListRow(icon: "sun.max", title: L("HDR / Dolby أولاً"),
                    subtitle: HDRSupport.eligible ? L("يقدّم مصادر HDR. ملفات MKV تبقى عادية.") : L("جوالك ما يعرض HDR الحين.")) {
                QSwitch(on: prefs.hdrFirst) { prefs.hdrFirst.toggle() }
                    .accessibilityIdentifier("settings.hdrFirst")
            }
            ListDivider()
            ListRow(icon: "forward.end", title: L("تخطي المقدمة تلقائياً")) {
                QSwitch(on: prefs.autoSkipIntro) { prefs.autoSkipIntro.toggle() }
                    .accessibilityIdentifier("settings.autoSkipIntro")
            }
            ListDivider()
            // QBB2-31: the content-advisory card when a film first plays (on by default).
            ListRow(icon: "exclamationmark.shield", title: L("التصنيف العمري عند البداية")) {
                QSwitch(on: prefs.startAdvisory) { prefs.startAdvisory.toggle() }
                    .accessibilityIdentifier("settings.startAdvisory")
            }
            ListDivider()
            // QBB2-27 (item 94): a warm tint and a slight dim over the picture for a dark room.
            ListRow(icon: "moon.stars", title: L("تعديل الألوان الليلي")) {
                QSwitch(on: cinemaCalibration) { cinemaCalibration.toggle() }
                    .accessibilityIdentifier("settings.cinemaCalibration")
            }
        }
    }

    // MARK: 5. audio

    private var audioSection: some View {
        GlassGroup(title: L("الصوت"), icon: "speaker.wave.2") {
            StackedListRow(icon: "waveform.circle", title: L("لغة الصوت"), detail: L("الأصلي = لغة العمل نفسه.")) {
                Segmented(options: AudioPreference.allCases, title: { Self.audioTitle($0) }, selection: $prefs.audio, idPrefix: "settings.audio")
            }
            ListDivider()
            ListRow(icon: "person.wave.2", title: L("شغّل المدبلج العربي أول")) {
                QSwitch(on: prefs.arabicDubFirst) { prefs.arabicDubFirst.toggle() }
                    .accessibilityIdentifier("settings.arabicDubFirst")
            }
        }
    }

    // MARK: 6. subtitles

    private var subtitleSection: some View {
        GlassGroup(title: L("الترجمة"), icon: "captions.bubble") {
            StackedListRow(icon: "character.bubble", title: L("لغة الترجمة")) {
                Segmented(options: Self.subtitleLanguages, title: { Self.languageTitle($0) }, selection: subtitleLanguage,
                          idPrefix: "settings.subLang")
            }
            ListDivider()
            ListRow(icon: "waveform", title: L("مزامنة الترجمة تلقائيًا دائمًا")) {
                QSwitch(on: prefs.autoSync) { prefs.autoSync.toggle() }
                    .accessibilityIdentifier("settings.autoSync")
            }
            ListDivider()
            Button { openSources(.subtitles) } label: {
                ListRow(icon: "text.bubble", title: L("خدمات الترجمة"), subtitle: subtitleServicesDetail) {
                    ListDisclosure()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("settings.subtitleServices")
        }
    }

    private var subtitleServicesDetail: String {
        subtitleServices.subsourceConnected ? L("SubSource متصل") : L("SubSource و OpenSubtitles")
    }

    // MARK: 7. sources and add-ons

    private var sourcesSection: some View {
        GlassGroup(title: L("المصادر والإضافات"), icon: "puzzlepiece.extension") {
            Button { openSources(nil) } label: {
                ListRow(icon: "puzzlepiece.extension.fill", title: L("إضافاتي"), subtitle: sourcesCount) {
                    ListDisclosure()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("settings.sources")
            ListDivider()
            Button { openSources(.debrid) } label: {
                ListRow(icon: "bolt.horizontal.circle", title: L("خدمات التورنت"), subtitle: debridDetail) {
                    ListDisclosure()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityIdentifier("settings.debrid")
            ListDivider()
            // QBB2-32: how the first source is chosen. Automatic stays the default (the pick as before).
            StackedListRow(icon: "hand.tap", title: L("اختيار المصدر"), detail: sourceChoiceDetail) {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(options: SourceChoiceMode.allCases, title: { Self.sourceChoiceTitle($0) },
                              selection: $prefs.sourceChoice, idPrefix: "settings.sourceChoice")
                    if prefs.sourceChoice == .keyword {
                        TextField("", text: $prefs.sourceWord,
                                  prompt: Text(L("مثلاً: 4K أو -CAM")).foregroundColor(Theme.text3))
                            .typeStyle(.pill)
                            .foregroundStyle(Theme.text)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .padding(.horizontal, Theme.Space.md)
                            .frame(height: Theme.tapMin)
                            .background(Theme.Site.field, in: RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
                                .strokeBorder(Theme.hairline2, lineWidth: Theme.hair))
                            .accessibilityIdentifier("settings.sourceWord")
                    }
                }
            }
            ListDivider()
            ListRow(icon: "eye.slash", title: L("إخفاء روابط التورنت")) {
                QSwitch(on: prefs.hideTorrent) { prefs.hideTorrent.toggle() }
                    .accessibilityIdentifier("settings.hideTorrent")
            }
        }
    }

    private var debridDetail: String {
        let names: [String] = DebridStore.order.filter { debrid.connected[$0] != nil }.map(\.name)
        return names.isEmpty ? L("غير متصل") : names.joined(separator: "، ")
    }

    /// Opens إضافاتي (presented by SettingsScreen) at one of its cards.
    private func openSources(_ focus: SourcesFocus.Target?) {
        SourcesFocus.pending = focus
        app.showSources = true
    }

    // MARK: 8. storage and history

    private var storageSection: some View {
        GlassGroup(title: L("التخزين والسجل"), icon: "internaldrive") {
            ListRow(icon: "arrow.down.circle", title: L("التنزيلات")) {
                Text(ByteSize.text(downloads.usedBytes))
                    .typeStyle(.footnote)
                    .foregroundStyle(Theme.text2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.downloadsUsage")
            ListDivider()
            clearHistoryRow
        }
    }

    // MARK: 9. about

    private var aboutSection: some View {
        GlassGroup(title: L("حول"), icon: "info.circle") {
            ListRow(icon: "number", title: L("الإصدار")) {
                // The version in monospace on a small glass pill.
                Text(Services.version)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Theme.control, in: Capsule())
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    // MARK: texts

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

    private static func languageTitle(_ code: String) -> String {
        switch code {
        case "ar": return L("عربي")
        case "en": return L("إنجليزي")
        default: return L("بدون")
        }
    }

    /// "N مفعّلة من M" when he has add-ons, "لا يوجد" when none.
    private var sourcesCount: String {
        let n = app.addons.items.count
        return n == 0 ? L("لا يوجد") : L("%@ مفعّلة من %@", "\(app.addons.enabled.count)", "\(n)")
    }

    // MARK: clear history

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
            ListRow(icon: "clock.arrow.circlepath", title: L("مسح السجل"), iconTint: Theme.red) {
                ZStack(alignment: .trailing) {
                    Text(L("اضغط مرة ثانية للمسح"))
                        .typeStyle(.footnote)
                        .foregroundStyle(Theme.red)
                        .opacity(clearStep == .confirm && !GlassMotion.hasGlass ? 1 : 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .opacity(clearStep == .done ? 1 : 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.text3)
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
