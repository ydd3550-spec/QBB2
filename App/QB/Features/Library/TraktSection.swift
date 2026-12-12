import SwiftUI
import UIKit
import QBKit

/// QBB2-27 (item 68): "Trakt" on the add-ons page (إضافاتي). He pastes the Client ID and Client Secret of his own
/// Trakt app, presses ربط, opens trakt.tv/activate and types the code shown here. Then: متصل, the last sync, زامن
/// الحين and قطع الاتصال. Problems are one quiet line inside the card (no toast).
struct TraktSection: View {
    @ObservedObject private var trakt = TraktStore.shared
    @ObservedObject private var extras = ExtrasStore.shared
    @State private var clientID = ""
    @State private var secret = ""
    @State private var copied = false
    @State private var open = false

    private var isConnected: Bool { if case .connected = trakt.status { return true }; return false }
    private var isWaiting: Bool { if case .waiting = trakt.status { return true }; return false }
    @Environment(\.openURL) private var openURL

    var body: some View {
        // Redesign stage 2: one Pear glass group (the accent icon and the title inside the card).
        GlassGroup(title: "Trakt", icon: "arrow.triangle.2.circlepath") {
                // QBB2-38: one compact row like the streaming services; the form opens under it.
                Button {
                    Haptics.tick()
                    withAnimation(Motion.control) { open.toggle() }
                } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: "T")
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color(red: 0.93, green: 0.13, blue: 0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text(verbatim: "Trakt").readingFont(15, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(isConnected ? L("متصل") : L("غير متصل"))
                            .typeStyle(.caption)
                            .foregroundStyle(isConnected ? Theme.onAccent : Theme.text2)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(isConnected ? Theme.accent : Theme.control, in: Capsule())
                            .fixedSize()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.text3)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .padding(.horizontal, Theme.Space.s2)
                    .frame(minHeight: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .accessibilityIdentifier("trakt.row")
                if open || isWaiting {
                    VStack(alignment: .leading, spacing: 10) {
                        switch trakt.status {
                        case .off: signInForm
                        case .waiting(let code, let url): waiting(code: code, url: url)
                        case .connected: connected
                        }
                        if let p = trakt.problem {
                            Text(p)
                                .font(Typo.caption())
                                .foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("trakt.problem")
                        }
                    }
                    .padding(.horizontal, Theme.Space.s2)
                    .padding(.bottom, Theme.Space.md)
                    .transition(.accordionContent)
                }
        }
        .padding(.horizontal, Theme.pad)
        .screenID("sources.trakt")
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool, id: String) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(title).foregroundColor(Theme.text3))
            } else {
                TextField("", text: text, prompt: Text(title).foregroundColor(Theme.text3))
            }
        }
        .font(AppFont.font(14, .medium))
        .foregroundStyle(Theme.text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 12)
        .frame(height: Theme.tapMin)
        .background(Theme.Site.field, in: RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous).strokeBorder(Theme.hairline2, lineWidth: Theme.hair))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier(id)
    }

    private var signInForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("زامن مشاهداتك مع Trakt. أنشئ تطبيقك هناك والصق المفتاحين."))
                .readingFont(13, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            field(trakt.hasClient ? L("محفوظ (اتركه فاضي)") : "Client ID", text: $clientID, secure: false, id: "trakt.clientID")
            field(trakt.hasClient ? L("محفوظ (اتركه فاضي)") : "Client Secret", text: $secret, secure: true, id: "trakt.secret")
            HStack(spacing: 10) {
                Button {
                    Haptics.press()
                    trakt.connect(clientID: clientID, secret: secret)
                    clientID = ""
                    secret = ""
                } label: {
                    Text(L("ربط"))
                        .typeStyle(.pill)
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 96, height: 44)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("trakt.connect")
                Button {
                    if let u = URL(string: "https://trakt.tv/oauth/applications/new") { openURL(u) }
                } label: {
                    Text(L("أنشئ تطبيقك"))
                        .typeStyle(.footnote)
                        .foregroundStyle(Theme.accent)
                        .frame(height: 44)
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("trakt.createApp")
            }
        }
    }

    private func waiting(code: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("افتح الرابط واكتب هذا الرمز:"))
                .typeStyle(.footnote)
                .foregroundStyle(Theme.text2)
            HStack(spacing: 10) {
                Text(verbatim: code)
                    .font(.system(size: 26, weight: .heavy, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("trakt.code")
                Spacer(minLength: 0)
                Button {
                    UIPasteboard.general.string = code
                    Haptics.confirm()
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("نسخ"))
                .accessibilityIdentifier("trakt.copy")
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 10) {
                Button {
                    if let u = URL(string: url) { openURL(u) }
                } label: {
                    HStack(spacing: 6) {
                        RingSpinner(dark: spinnerDark, size: 14)
                        Text(L("افتح Trakt")).typeStyle(.pill)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("trakt.open")
                Button(L("إلغاء")) { trakt.cancelSignIn() }
                    .typeStyle(.footnote)
                    .foregroundStyle(Theme.text2)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("trakt.cancel")
            }
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Theme.accent).frame(width: 8, height: 8)
                Text(L("متصل")).typeStyle(.pill).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                if let last = extras.data.traktLastSync {
                    Text(L("آخر مزامنة %@", Self.relative(last)))
                        .font(Typo.caption())
                        .foregroundStyle(Theme.text3)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trakt.status")
            HStack(spacing: 10) {
                Button {
                    Haptics.press()
                    Task { await trakt.sync() }
                } label: {
                    HStack(spacing: 6) {
                        if trakt.syncing { RingSpinner(dark: spinnerDark, size: 14) }
                        Text(L("زامن الحين")).typeStyle(.pill)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .disabled(trakt.syncing)
                .accessibilityIdentifier("trakt.sync")
                Button(L("قطع الاتصال")) { trakt.disconnect() }
                    .typeStyle(.footnote)
                    .foregroundStyle(Theme.red)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("trakt.disconnect")
            }
        }
    }

    /// A spinner on the accent: dark on the light accents, white on the darker ones.
    private var spinnerDark: Bool { ThemeStore.shared.accent.onColor == .black }

    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.language.locale
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}
