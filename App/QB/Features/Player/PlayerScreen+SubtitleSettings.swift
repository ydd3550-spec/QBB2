import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: settings (QBB2-18, TryBox's الإعدادات): picture size, playback, the subtitle size and style

    /// QBB2-57: the settings' height (an estimate from the fixed rows below; only sizes the list, never measured).
    /// Redesign: the subtitle look (preview, colours, position, background) moved to الصوت والترجمة's المظهر; the
    /// list keeps the quick size and style. 3 × (18 + 6) + 32 + 38 + (32 + 6 + 32) + 2 × 14 + 10 + 30 (one literal).
    static let settingsHeight: CGFloat = 290

    static let subtitleColors: [SubtitleSettings.TextColor] = [.white, .yellow, .cyan, .green]

    var settingsControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            controlGroup(L("أبعاد الفيديو")) {
                HStack(spacing: 4) {
                    choice(title: L("ملاءمة"), on: !prefs.fillScreen, id: "settings.fit", group: "fill") { player.setFill(false) }
                    choice(title: L("ملء الشاشة"), on: prefs.fillScreen, id: "settings.fill", group: "fill") { player.setFill(true) }
                }
            }
            controlGroup(L("التشغيل")) {
                Toggle(isOn: $prefs.autoSkipIntro) {
                    Text(L("تخطي المقدمة تلقائيًا"))
                        .font(PlayerKit.font(13, .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .tint(Theme.switchTint)
                .controlSize(.mini)
                .padding(.horizontal, 12)
                .frame(height: Self.rowHeight)
                .playerRowSurface(on: false)
                .accessibilityIdentifier("settings.autoSkipIntro")
            }
            controlGroup(L("مظهر الترجمة")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                            choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "settings.subSize.\(size.rawValue)", group: "settings.size") {
                                subtitlePrefs.settings.size = size
                            }
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                            choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "settings.subStyle.\(style.rawValue)", group: "settings.style") {
                                subtitlePrefs.settings.style = style
                            }
                        }
                    }
                }
            }
        }
    }

    /// "هكذا ستظهر الترجمة" in his look, over a soft dark scene (TryBox's preview; Infuse's sample line).
    var subtitlePreview: some View {
        let c = subtitlePrefs.settings.color.rgb
        let shape = RoundedRectangle(cornerRadius: PlayerKit.rowRadius, style: .continuous)
        let text = Text(L("هكذا ستظهر الترجمة"))
            .font(.system(size: 15 * CGFloat(min(1.3, subtitlePrefs.settings.textScale)), weight: .semibold))
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        return Group {
            switch subtitlePrefs.settings.style {
            case .outline:
                text
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .shadow(color: .black, radius: 0, x: -1, y: -1)
                    .shadow(color: .black, radius: 0, x: 1, y: -1)
                    .shadow(color: .black, radius: 0, x: -1, y: 1)
            case .box:
                text
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(subtitlePrefs.settings.boxOpacity), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            case .shadow:
                text.shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .background {
            // A dusk-like scene (light at the top, dark below) so every style and colour reads as it would on film.
            shape.fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.2)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: Theme.hair).allowsHitTesting(false))
        .animation(Motion.snappy, value: subtitlePrefs.settings.style)
        .accessibilityIdentifier("settings.subPreview")
    }

    func colorDot(_ c: SubtitleSettings.TextColor, index: Int) -> some View {
        let on = subtitlePrefs.settings.color == c
        let v = c.rgb
        return Button {
            Haptics.tick()
            withAnimation(Motion.snappy) { subtitlePrefs.settings.color = c }
        } label: {
            Circle()
                .fill(Color(red: v.r, green: v.g, blue: v.b))
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: Theme.hair))
                .padding(3)
                .overlay(Circle().strokeBorder(Theme.accent, lineWidth: on ? 2 : 0))
                .frame(width: 32, height: 32)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(c.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("settings.subColor.\(index)")
    }

    /// A labelled slider row on the panel's row surface (the label on the leading side, the track filling the rest).
    func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(PlayerKit.font(12, .semibold))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 58, alignment: .leading)
            Slider(value: value, in: range)
                .tint(Theme.accent)
                .controlSize(.small)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .playerRowSurface(on: false)
    }

    // MARK: الترجمة column (redesign): sync and timing, then the look (المظهر)

    var subtitleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.vertical, 6)
            PlayerSectionTitle(title: L("المزامنة والتوقيت"), icon: "waveform")
            labeledRow(L("مزامنة تلقائية")) {
                HStack(spacing: 4) {
                    choice(title: L("تشغيل"), on: prefs.autoSync, id: "subs.autoOn", group: "sync") { player.setAutoSync(true) }
                    choice(title: L("إيقاف"), on: !prefs.autoSync, id: "subs.autoOff", group: "sync") { player.setAutoSync(false) }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Text(syncLine)
                    .font(PlayerKit.font(11, .medium))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .accessibilityIdentifier("subs.syncState")
                timingButton(icon: "arrow.triangle.2.circlepath", title: L("أعد المزامنة"), id: "subs.resync",
                             busy: player.syncState == .listening) { player.resync() }
                    .frame(width: 128)
                    .disabled(!prefs.autoSync)
                    .opacity(prefs.autoSync ? 1 : 0.5)
            }
            .padding(.horizontal, 2)
            labeledRow(L("التوقيت")) {
                HStack(spacing: 4) {
                    timingButton(icon: "minus", title: L("أبكر"), id: "subs.earlier") { player.subtitlesEarlier() }
                    Text(L("%@ ث", player.subtitleTiming.offsetLabel))
                        .font(Typo.mono(13))
                        .foregroundStyle(Theme.text)
                        // QBB2-22: the number rolls to its new value right beside the button (no toast).
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: player.subtitleTiming.offset)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 60, height: PlayerKit.choiceHeight)
                        .accessibilityIdentifier("subs.offset")
                        .accessibilityValue(player.subtitleTiming.offsetLabel)
                    timingButton(icon: "plus", title: L("أخّر"), id: "subs.later") { player.subtitlesLater() }
                }
            }

            PlayerSectionTitle(title: L("المظهر"), icon: "textformat")
                .padding(.top, 10)
            subtitlePreview
            labeledRow(L("الحجم")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                        choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "subs.size.\(size.rawValue)", group: "subs.size") {
                            subtitlePrefs.settings.size = size
                        }
                    }
                }
            }
            // QBB2-22: finer text size (saved), on top of صغير / وسط / كبير.
            labeledRow(L("حجم الخط")) {
                HStack(spacing: 4) {
                    timingButton(icon: "textformat.size.smaller", title: L("أصغر"), id: "subs.font.smaller") {
                        subtitlePrefs.settings.smallerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale <= SubtitleSettings.scaleRange.lowerBound)
                    Text(verbatim: "\(Int((subtitlePrefs.settings.textScale * 100).rounded()))%")
                        .font(Typo.mono(13))
                        .foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: subtitlePrefs.settings.textScale)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 60, height: PlayerKit.choiceHeight)
                        .accessibilityIdentifier("subs.font.scale")
                    timingButton(icon: "textformat.size.larger", title: L("أكبر"), id: "subs.font.larger") {
                        subtitlePrefs.settings.biggerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale >= SubtitleSettings.scaleRange.upperBound)
                }
            }
            labeledRow(L("الشكل")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                        choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "subs.style.\(style.rawValue)", group: "subs.style") {
                            subtitlePrefs.settings.style = style
                        }
                    }
                }
            }
            labeledRow(L("اللون")) {
                HStack(spacing: 6) {
                    ForEach(Array(Self.subtitleColors.enumerated()), id: \.element) { i, c in
                        colorDot(c, index: i)
                    }
                    Spacer(minLength: 0)
                }
            }
            slider(L("الموضع"), value: Binding(get: { subtitlePrefs.settings.lift },
                                                set: { subtitlePrefs.settings.lift = $0 }),
                   range: 0...1, id: "settings.subLift")
            slider(L("الخلفية"), value: Binding(get: { subtitlePrefs.settings.boxOpacity },
                                                 set: { subtitlePrefs.settings.boxOpacity = $0 }),
                   range: 0.2...1, id: "settings.subBox")
                .opacity(subtitlePrefs.settings.style == .box ? 1 : 0.45)
                .disabled(subtitlePrefs.settings.style != .box)
        }
    }

    /// One plain line: the sync is automatic; the button only syncs again now (item 42b).
    var syncLine: String {
        switch player.syncState {
        case .off: return L("المزامنة موقفة. عدّل التوقيت بيدك.")
        case .listening: return L("جارٍ مطابقة الترجمة مع الكلام...")
        case .synced:
            let off = player.subtitleTiming.autoOffset
            guard abs(off) >= 0.05 else { return L("الترجمة مطابقة للكلام تلقائيًا.") }
            return L("تمت المطابقة (%@ ث)", "\u{2066}" + String(format: "%+.1f", off) + "\u{2069}")
        case .needsPlaying: return L("شغّل الفيلم عشان أطابق الترجمة مع الكلام.")
        case .notAddonSubtitle: return L("اختر ترجمة خارجية أول.")
        case .unsure: return L("ما ضبط التوقيت. عدّله بيدك.")
        case .idle: return L("تتطابق الترجمة مع الكلام تلقائيًا.")
        }
    }

    /// A group in the small settings list: a quiet title above its control (PlayerSectionTitle's look).
    func controlGroup<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PlayerSectionTitle(title: title)
            content()
        }
    }

    /// Apple TV / Infuse: a setting's name on the leading side, its options filling the rest of the row.
    func labeledRow<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(PlayerKit.font(12, .semibold))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 78, alignment: .leading)
            content()
                .frame(maxWidth: .infinity)
        }
        .frame(minHeight: Self.rowHeight)
        .padding(.horizontal, 2)
    }

    func sizeTitle(_ s: SubtitleSettings.Size) -> String {
        switch s {
        case .small: return L("صغير")
        case .medium: return L("وسط")
        case .large: return L("كبير")
        }
    }

    func styleTitle(_ s: SubtitleSettings.Style) -> String {
        switch s {
        case .outline: return L("إطار")
        case .box: return L("خلفية")
        case .shadow: return L("ظل")
        }
    }

    /// One option of a small set (`group` names the set): the accent face slides to the new option. QBB2-57: no glass
    /// lens (it was glass on the list's glass).
    func choice(title: String, on: Bool, id: String, group: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: PlayerKit.choiceRadius, style: .continuous)
        return Button {
            Haptics.tick()
            withAnimation(Motion.snappy) { action() }
        } label: {
            Text(title)
                .font(PlayerKit.font(13, on ? .bold : .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: PlayerKit.choiceHeight)
                .background {
                    ZStack {
                        shape.fill(PlayerKit.rowFill)
                        if on {
                            shape.fill(Theme.accent).matchedGeometryEffect(id: "choice.\(group)", in: choiceNS)
                        }
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func timingButton(icon: String, title: String, id: String, busy: Bool = false,
                      action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: PlayerKit.choiceRadius, style: .continuous)
        return Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    Image(systemName: icon).font(.system(size: 11, weight: .bold)).opacity(busy ? 0 : 1)
                    if busy { RingSpinner(size: 11) }
                }
                Text(title).font(PlayerKit.font(12, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: PlayerKit.choiceHeight)
            .background(PlayerKit.rowFill, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
    }

    /// A track (a sound, a subtitle file): the name and a small line; the one playing gets the brighter surface
    /// and an accent check (Apple TV), never a white or red fill.
    func trackRow(name: String, caption: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(PlayerKit.font(13, on ? .bold : .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(PlayerKit.font(10, .medium))
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if on { PlayerCheck() }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .playerRowSurface(on: on)
            .contentShape(RoundedRectangle(cornerRadius: PlayerKit.rowRadius, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: stopped after the start

    var stoppedCard: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 16) {
                PrimaryButton(title: L("مصدر ثاني"), height: 44) { openPanel(.sources) }
                    .frame(width: 180)
                    .accessibilityIdentifier("player.otherSource")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PlayerRoundButton(icon: "xmark", size: 40, label: L("إغلاق")) { close() }
                .accessibilityIdentifier("player.stoppedClose")
                .padding(.horizontal, 12)
                .padding(.top, 4)
        }
        .background(Color.black.opacity(0.6).ignoresSafeArea())
        .screenID("player.stopped")
    }
}
