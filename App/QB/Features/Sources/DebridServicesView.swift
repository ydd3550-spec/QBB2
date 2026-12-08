import SwiftUI
import QBKit

/// QBB2-14: "خدمات البث" on the add-ons page: TorBox, Real-Debrid, Premiumize and AllDebrid. Each row shows the
/// service's mark, its name and متصل / غير متصل; a tap opens the key field ("الصق مفتاح الـ API هنا"), a red اتصال
/// that checks the key with the service before keeping it, "أين أجد مفتاحي؟" to the service's key page, and قطع
/// الاتصال once connected. With a service connected, the player also plays the add-ons' torrent results through it.
struct DebridServicesSection: View {
    @ObservedObject private var store = DebridStore.shared
    @State private var open: DebridService?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            Text(L("خدمات البث"))
                .font(Typo.section())
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.pad)
            VStack(spacing: 0) {
                ForEach(Array(DebridStore.order.enumerated()), id: \.element) { i, s in
                    VStack(spacing: 0) {
                        if i > 0 { Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.leading, 66) }
                        DebridRow(service: s, connected: store.connected[s], expanded: open == s) {
                            // QBB2-19 (Liquid Glass UI Accordion): the row grows into a glass card on a spring.
                            withAnimation(open == s ? GlassMotion.fold : GlassMotion.pour) { open = open == s ? nil : s }
                        }
                    }
                }
            }
            .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, Theme.pad)
            Text(L("مع خدمة متصلة يشغّل التطبيق روابط التورنت من إضافاتك عبرها، الجاهز منها فقط."))
                .font(Typo.caption())
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.pad)
        }
        .screenID("sources.debrid")
    }
}

/// The red of the reference screen's "اتصال" (the only red on the page).
private let connectRed = Color(red: 0.89, green: 0.11, blue: 0.16)

private struct DebridRow: View {
    let service: DebridService
    /// The account name when connected ("" when the service gave none), nil when not connected.
    let connected: String?
    let expanded: Bool
    let toggle: () -> Void

    @State private var key = ""
    @State private var busy = false
    /// What the last اتصال said, shown inside the button for a moment.
    @State private var answer: Answer?
    @State private var confirmingDisconnect = false
    @FocusState private var focused: Bool
    /// QBB2-19: the key field and its ⨯ droplet are one glass body (iOS 26).
    @Namespace private var fieldNS
    @Environment(\.openURL) private var openURL

    enum Answer { case wrongKey, noAnswer }

    private var isOn: Bool { connected != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    // QBB2-16: the service's own icon (its mark while it loads or when there is none).
                    ServiceLogo(url: ServiceLogo.siteIcon(service.keyPage.host), letter: service.mark, size: 40, on: isOn)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(service.name).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                        if let connected, !connected.isEmpty {
                            Text(connected).font(Typo.caption()).foregroundStyle(Theme.text3).lineLimit(1)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    statusChip
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.leading, 14)
                .padding(.trailing, 14)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityValue(isOn ? "connected" : "disconnected")
            .accessibilityIdentifier("debrid.row.\(service.rawValue)")

            if expanded {
                details
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.accordionContent)
            }
        }
        .accordionCard(expanded)
    }

    private var statusChip: some View {
        Text(isOn ? L("متصل") : L("غير متصل"))
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(isOn ? Color.black : Theme.text2)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(isOn ? Color.white : Color.clear, in: Capsule())
            // QBB2-19 (Liquid Glass UI Badge): the "not connected" chip is a small glass badge on iOS 26.
            .glassBadge(Capsule()) { Capsule().fill(Color.white.opacity(isOn ? 0 : 0.10)) }
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("debrid.status.\(service.rawValue)")
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isOn {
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
                            .accessibilityIdentifier("debrid.key.\(service.rawValue)")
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
                        .accessibilityIdentifier("debrid.paste.\(service.rawValue)")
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
                                 id: "debrid.clear.\(service.rawValue)", ns: fieldNS, label: L("مسح")) {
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
                openURL(service.keyPage)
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
            .accessibilityIdentifier("debrid.help.\(service.rawValue)")
        }
    }

    private var connectButton: some View {
        let empty = key.trimmingCharacters(in: .whitespaces).isEmpty
        return Button { connect() } label: {
            ZStack {
                if busy {
                    RingSpinner(dark: false)
                } else if let answer {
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
        .accessibilityIdentifier("debrid.connect.\(service.rawValue)")
    }

    private var disconnectButton: some View {
        Button {
            if confirmingDisconnect {
                Haptics.confirm()
                DebridStore.shared.disconnect(service)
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
        .accessibilityIdentifier("debrid.disconnect.\(service.rawValue)")
    }

    private func connect() {
        guard !busy else { return }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { focused = true; return }
        busy = true
        answer = nil
        Task {
            let result = await DebridStore.shared.connect(service, key: k)
            busy = false
            switch result {
            case .valid:
                Haptics.success()
                key = ""
                focused = false
            case .invalid, .unreachable:
                Haptics.tick()
                answer = result == .invalid ? .wrongKey : .noAnswer
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                answer = nil
            }
        }
    }
}
