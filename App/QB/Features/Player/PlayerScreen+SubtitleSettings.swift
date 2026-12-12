import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: settings (QBB2-18, TryBox's الإعدادات): picture size, playback, the subtitle look

    /// QBB2-57: the settings' height (an estimate from the fixed rows below; only sizes the list, never measured).
    static let settingsHeight: CGFloat = 382  // 3×20 + 2×10 + 30 + 30 + (44 + 28 + 4×30 + 5×8) + 10 (one literal: QBB2-71, type-check time)

    static let subtitleColors: [SubtitleSettings.TextColor] = [.white, .yellow, .cyan, .green]

    var settingsControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlGroup(L("أبعاد الفيديو")) {
                HStack(spacing: 4) {
                    choice(title: L("ملاءمة"), on: !prefs.fillScreen, id: "settings.fit", group: "fill") { player.setFill(false) }
                    choice(title: L("ملء الشاشة"), on: prefs.fillScreen, id: "settings.fill", group: "fill") { player.setFill(true) }
                }
            }
            controlGroup(L("التشغيل")) {
                Toggle(isOn: $prefs.autoSkipIntro) {
                    Text(L("تخطي المقدمة تلقائيًا"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .tint(Theme.switchTint)
                .controlSize(.mini)
                .padding(.horizontal, 10)
                .frame(height: Self.rowHeight)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("settings.autoSkipIntro")
            }
            controlGroup(L("مظهر الترجمة")) {
                VStack(alignment: .leading, spacing: 8) {
                    subtitlePreview
                    HStack(spacing: 10) {
                        ForEach(Array(Self.subtitleColors.enumerated()), id: \.element) { i, c in
                            colorDot(c, index: i)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 28)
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
        }
    }

    /// "هكذا ستظهر الترجمة" in his look, on a dark card (TryBox's preview).
    var subtitlePreview: some View {
        let c = subtitlePrefs.settings.color.rgb
        let text = Text(L("هكذا ستظهر الترجمة"))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b))
            .lineLimit(1)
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
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(Color(white: 0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("settings.subPreview")
    }

    func colorDot(_ c: SubtitleSettings.TextColor, index: Int) -> some View {
        let on = subtitlePrefs.settings.color == c
        let v = c.rgb
        return Button {
            Haptics.tick()
            subtitlePrefs.settings.color = c
        } label: {
            Circle()
                .fill(Color(red: v.r, green: v.g, blue: v.b))
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: Theme.hair))
                .padding(3)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: on ? 2 : 0))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(c.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("settings.subColor.\(index)")
    }

    func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range)
                .tint(Theme.accent)
                .controlSize(.small)
                .accessibilityIdentifier(id)
        }
        .frame(height: 30)
    }

    // MARK: subtitle sync, size, style and timing

    /// QBB2-57: five groups (gap 8 + header 20 + row 30) + the hairline + the sync line (an estimate, never measured).
    static let subtitleControlsHeight: CGFloat = 336  // 5 × (8 + 20 + 30) + 8 + 38

    var subtitleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.top, 4)
            controlGroup(L("مزامنة تلقائية")) {
                HStack(spacing: 4) {
                    choice(title: L("تشغيل"), on: prefs.autoSync, id: "subs.autoOn", group: "sync") { player.setAutoSync(true) }
                    choice(title: L("إيقاف"), on: !prefs.autoSync, id: "subs.autoOff", group: "sync") { player.setAutoSync(false) }
                    timingButton(icon: "arrow.triangle.2.circlepath", title: L("أعد المزامنة"), id: "subs.resync",
                                 busy: player.syncState == .listening) { player.resync() }
                        .disabled(!prefs.autoSync)
                        .opacity(prefs.autoSync ? 1 : 0.5)
                }
            }
            Text(syncLine)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.text3)
                .lineLimit(2)
                .frame(height: 30, alignment: .topLeading)
                .accessibilityIdentifier("subs.syncState")
            controlGroup(L("الحجم")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                        choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "subs.size.\(size.rawValue)", group: "subs.size") {
                            subtitlePrefs.settings.size = size
                        }
                    }
                }
            }
            // QBB2-22: finer text size (saved), on top of صغير / وسط / كبير.
            controlGroup(L("حجم الخط")) {
                HStack(spacing: 4) {
                    timingButton(icon: "textformat.size.smaller", title: L("أصغر"), id: "subs.font.smaller") {
                        subtitlePrefs.settings.smallerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale <= SubtitleSettings.scaleRange.lowerBound)
                    Text(verbatim: "\(Int((subtitlePrefs.settings.textScale * 100).rounded()))%")
                        .font(Typo.mono(12))
                        .foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: subtitlePrefs.settings.textScale)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 52, height: 30)
                        .accessibilityIdentifier("subs.font.scale")
                    timingButton(icon: "textformat.size.larger", title: L("أكبر"), id: "subs.font.larger") {
                        subtitlePrefs.settings.biggerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale >= SubtitleSettings.scaleRange.upperBound)
                }
            }
            controlGroup(L("الشكل")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                        choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "subs.style.\(style.rawValue)", group: "subs.style") {
                            subtitlePrefs.settings.style = style
                        }
                    }
                }
            }
            controlGroup(L("التوقيت")) {
                HStack(spacing: 4) {
                    timingButton(icon: "minus", title: L("أبكر"), id: "subs.earlier") { player.subtitlesEarlier() }
                    Text(L("%@ ث", player.subtitleTiming.offsetLabel))
                        .font(Typo.mono(12))
                        .foregroundStyle(Theme.text)
                        // QBB2-22: the number rolls to its new value right beside the button (no toast).
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: player.subtitleTiming.offset)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 52, height: 30)
                        .accessibilityIdentifier("subs.offset")
                        .accessibilityValue(player.subtitleTiming.offsetLabel)
                    timingButton(icon: "plus", title: L("أخّر"), id: "subs.later") { player.subtitlesLater() }
                }
            }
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

    func controlGroup<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        // QBB2-57: one header look for every group in every list: small, quiet, with a little room above.
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .frame(height: 16)
                .padding(.horizontal, 2)
            content()
        }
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

    /// One option of a small set (`group` names the set): the white face slides to the new option. QBB2-57: no glass
    /// lens any more (it was glass on the list's glass).
    func choice(title: String, on: Bool, id: String, group: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button {
            Haptics.tick()
            withAnimation(Motion.snappy) { action() }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background {
                    ZStack {
                        shape.fill(Color.white.opacity(0.08))
                        if on {
                            shape.fill(Color.white).matchedGeometryEffect(id: "choice.\(group)", in: choiceNS)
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
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 4) {
                ZStack {
                    Image(systemName: icon).font(.system(size: 11, weight: .bold)).opacity(busy ? 0 : 1)
                    if busy { RingSpinner(size: 11) }
                }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
    }

    func trackRow(name: String, caption: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(on ? Color.black.opacity(0.6) : Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                // QBB2-19 (Liquid Glass UI Checkbox): the mark under a clear glass cap on iOS 26.
                // QBB2-57: a plain check (no glass cap on the list's glass).
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(on ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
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
