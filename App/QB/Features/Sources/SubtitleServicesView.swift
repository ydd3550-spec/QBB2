import SwiftUI
import QBKit

/// QBB2-16: "خدمات الترجمة" on the add-ons page, under خدمات البث: SubSource (his own free API key, checked with
/// SubSource before it is kept in the Keychain) and OpenSubtitles (the add-on, nothing to set). The same row, key
/// field, paste, red اتصال, "أين أجد مفتاحي؟" and قطع الاتصال as the debrid rows.
struct SubtitleServicesSection: View {
    @ObservedObject private var store = SubtitleProviderStore.shared
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            Text(L("خدمات الترجمة"))
                .font(Typo.section())
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.pad)
            VStack(spacing: 0) {
                SubSourceRow(connected: store.subsourceConnected, expanded: open) {
                    // QBB2-19 (Liquid Glass UI Accordion): the row grows into a glass card on a spring.
                    withAnimation(open ? GlassMotion.fold : GlassMotion.pour) { open.toggle() }
                }
                Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.leading, 66)
                HStack(spacing: 12) {
                    ServiceLogo(url: nil, letter: "O", size: 40, on: true)
                    Text("OpenSubtitles").font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("يعمل تلقائيًا"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .glassBadge(Capsule()) { Capsule().fill(Color.white.opacity(0.10)) }
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 60)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("subsvc.row.opensubtitles")
            }
            .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, Theme.pad)
            Text(L("مع مفتاح SubSource تلقى ترجمات عربية أكثر، خاصة للمسلسلات التركية. المفتاح مجاني ويبقى في جوالك فقط."))
                .font(Typo.caption())
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.pad)
        }
        .screenID("sources.subtitles")
    }
}

/// The red of "اتصال" (as on the debrid rows).
private let connectRed = Color(red: 0.89, green: 0.11, blue: 0.16)

private struct SubSourceRow: View {
    let connected: Bool
    let expanded: Bool
    let toggle: () -> Void

    @State private var key = ""
    @State private var busy = false
    @State private var answer: SubtitleProviderStore.Answer?
    @State private var confirmingDisconnect = false
    @FocusState private var focused: Bool
    /// QBB2-19: the key field and its ⨯ droplet are one glass body (iOS 26).
    @Namespace private var fieldNS
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    ServiceLogo(url: nil, letter: "S", size: 40, on: connected)
                    Text("SubSource").font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(connected ? L("متصل") : L("غير متصل"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(connected ? Color.black : Theme.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(connected ? Color.white : Color.clear, in: Capsule())
                        // QBB2-19 (Liquid Glass UI Badge): the "not connected" chip is a small glass badge on iOS 26.
                        .glassBadge(Capsule()) { Capsule().fill(Color.white.opacity(connected ? 0 : 0.10)) }
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("subsvc.status.subsource")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityValue(connected ? "connected" : "disconnected")
            .accessibilityIdentifier("subsvc.row.subsource")

            if expanded {
                details
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.accordionContent)
            }
        }
        .accordionCard(expanded)
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if connected {
                disconnectButton
            } else {
                HStack(spacing: 6) {
                    HStack(spacing: 8) {
                        SecureField("", text: $key, prompt: Text(L("الصق مفتاح الـ API هنا")).foregroundColor(Theme.text3))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.password)
                            .submitLabel(.go)
                            .focused($focused)
                            .onSubmit { connect() }
                            .accessibilityIdentifier("subsvc.key.subsource")
                        PasteButton(payloadType: String.self) { strings in
                            guard let first = strings.first else { return }
                            Task { @MainActor in
                                key = first.trimmingCharacters(in: .whitespacesAndNewlines)
                                connect()
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .tint(Theme.Site.pasteFill)
                        .controlSize(.small)
                        .accessibilityIdentifier("subsvc.paste.subsource")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .frame(height: 48)
                    // QBB2-19 (Liquid Glass UI Input): dark glass field on iOS 26 (solid before); a ⨯ droplet pinches off
                    // its end while a key is typed and melts back in when cleared.
                    .glassSurface(RoundedRectangle(cornerRadius: 13, style: .continuous), style: .field) {
                        RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.Site.field)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    ClearDroplet(visible: !key.isEmpty, tint: Theme.text3, iconSize: CGFloat(16), hitWidth: CGFloat(32),
                                 id: "subsvc.clear.subsource", ns: fieldNS, label: L("مسح")) {
                        key = ""
                    }
                }
                .glassMorphGroup(spacing: CGFloat(8))
                .animation(Motion.reduceMotion ? Motion.quickFade : GlassMotion.pour, value: key.isEmpty)
                .environment(\.layoutDirection, .leftToRight)
                connectButton
            }
            Button {
                Haptics.tick()
                if let u = URL(string: "https://subsource.net/dashboard/api") { openURL(u) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle").font(.system(size: 13, weight: .semibold))
                    Text(L("أين أجد مفتاحي؟")).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.text2)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityIdentifier("subsvc.help.subsource")
        }
    }

    private var connectButton: some View {
        let empty = key.trimmingCharacters(in: .whitespaces).isEmpty
        return Button { connect() } label: {
            ZStack {
                if busy {
                    RingSpinner(dark: false)
                } else if let answer, answer != .connected {
                    Text(answer == .wrongKey ? L("المفتاح غير صحيح") : L("ما وصلنا للخدمة، جرّب بعد شوي"))
                        .font(Typo.button())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(L("اتصال")).font(Typo.button())
                }
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(connectRed.opacity(empty && answer == nil ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .animation(Motion.fade, value: busy)
        }
        .buttonStyle(FlatPressStyle())
        .disabled(busy)
        .accessibilityLabel(L("اتصال"))
        .accessibilityIdentifier("subsvc.connect.subsource")
    }

    private var disconnectButton: some View {
        Button {
            if confirmingDisconnect {
                Haptics.confirm()
                SubtitleProviderStore.shared.disconnectSubSource()
                confirmingDisconnect = false
                key = ""
            } else {
                Haptics.tick()
                withAnimation(Motion.control) { confirmingDisconnect = true }
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    withAnimation(Motion.control) { confirmingDisconnect = false }
                }
            }
        } label: {
            Text(confirmingDisconnect ? L("اضغط مرة ثانية لقطع الاتصال") : L("قطع الاتصال"))
                .font(Typo.button())
                .foregroundStyle(confirmingDisconnect ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(confirmingDisconnect ? Color.white : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("subsvc.disconnect.subsource")
    }

    private func connect() {
        guard !busy else { return }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { focused = true; return }
        busy = true
        answer = nil
        Task {
            let result = await SubtitleProviderStore.shared.connectSubSource(k)
            busy = false
            switch result {
            case .connected:
                Haptics.success()
                key = ""
                focused = false
            case .wrongKey, .noAnswer:
                Haptics.tick()
                answer = result
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                answer = nil
            }
        }
    }
}
