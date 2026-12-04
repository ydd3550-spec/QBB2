import SwiftUI

/// Settings: one small panel (language and version, no advanced options). Drawn by the app over everything, full
/// width from the bottom edge, so nothing of the screen behind peeks out at its sides (the system's floating sheet
/// left slivers of Home showing at the edges). Tap outside, the close button, or a swipe down closes it.
struct SettingsPanel: View {
    @EnvironmentObject private var app: AppState
    @State private var shown = false
    @State private var drag: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            // Dark enough that nothing of the page behind shows beside the panel's rounded top corners.
            Color.black.opacity(shown ? 0.78 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
            SettingsView { close() }
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, bottomLeadingRadius: 0,
                                           bottomTrailingRadius: 0, topTrailingRadius: Theme.Radius.sheet, style: .continuous)
                        .fill(Theme.layer1)
                        .overlay(alignment: .top) {
                            UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, bottomLeadingRadius: 0,
                                                   bottomTrailingRadius: 0, topTrailingRadius: Theme.Radius.sheet, style: .continuous)
                                .stroke(Theme.hairline, lineWidth: 0.5)
                        }
                        .ignoresSafeArea(edges: .bottom)
                }
                .offset(y: Motion.reduceMotion ? 0 : (shown ? drag : 420))
                .opacity(Motion.reduceMotion && !shown ? 0 : 1)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { v in drag = max(0, v.translation.height) }
                        .onEnded { v in
                            if v.translation.height > 80 || v.predictedEndTranslation.height > 200 {
                                close()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                            }
                        }
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onAppear {
            withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.3)) { shown = true }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private func close() {
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.24), completionCriteria: .logicallyComplete) {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Capsule()
                .fill(Color.white.opacity(0.3))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .accessibilityHidden(true)
            HStack {
                Text(L("الإعدادات")).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                CircleButton(icon: "xmark", size: 32) { onClose() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("settings.close")
            }

            VStack(spacing: 0) {
                row(icon: "globe", title: L("اللغة")) {
                    Segmented(options: AppLanguage.allCases, title: { $0.nativeName }, selection: $app.language, idPrefix: "settings.lang")
                        .frame(width: 190)
                }
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 14)
                row(icon: "captions.bubble", title: L("الترجمة")) {
                    Segmented(options: Self.subtitleLanguages, title: { Self.languageTitle($0) }, selection: subtitleLanguage,
                              idPrefix: "settings.subLang")
                        .frame(width: 200)
                }
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 14)
                Button { app.showSources = true } label: {
                    row(icon: "puzzlepiece.extension", title: L("المصادر")) {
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
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 14)
                clearHistoryRow
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 14)
                row(icon: "info.circle", title: L("الإصدار")) {
                    Text(Services.version)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))

            HStack(spacing: 6) {
                Image("Logo").resizable().interpolation(.high).scaledToFit().frame(width: 16, height: 16)
                Text(L("بيانات الأعمال من TMDB")).font(Typo.caption()).foregroundStyle(Theme.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, Theme.pad)
        .frame(maxWidth: .infinity)
        .screenID("settings.sheet")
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
        .buttonStyle(FlatPressStyle())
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
            Text(title).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
    }
}
