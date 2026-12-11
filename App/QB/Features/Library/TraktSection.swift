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
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            Text(verbatim: "Trakt")
                .font(Typo.section())
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.pad)
            VStack(alignment: .leading, spacing: 0) {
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
                        Text(verbatim: "Trakt").font(Typo.rowTitle()).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(isConnected ? L("متصل") : L("غير متصل"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(isConnected ? Color.black : Theme.text2)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(isConnected ? Color.white : Color.white.opacity(0.10), in: Capsule())
                            .fixedSize()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.text3)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 54)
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
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .transition(.accordionContent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Site.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, Theme.pad)
        }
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
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Theme.text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.Site.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier(id)
    }

    private var signInForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("زامن اللي شفته مع حسابك في Trakt (الاتجاهين، وما ينحذف شي). أنشئ تطبيقك من trakt.tv/oauth/applications وحط فيه الرابط urn:ietf:wg:oauth:2.0:oob، وبعدين انسخ المفتاحين هنا."))
                .font(.system(size: 13, weight: .medium))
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
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 96, height: 44)
                        .background(Theme.red, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("trakt.connect")
                Button {
                    if let u = URL(string: "https://trakt.tv/oauth/applications/new") { openURL(u) }
                } label: {
                    Text(L("أنشئ تطبيقك"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text2)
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
                .font(.system(size: 13, weight: .medium))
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
                        RingSpinner(size: 14)
                        Text(L("افتح Trakt")).font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.red, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("trakt.open")
                Button(L("إلغاء")) { trakt.cancelSignIn() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("trakt.cancel")
            }
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Color.green).frame(width: 8, height: 8)
                Text(L("متصل")).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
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
                        if trakt.syncing { RingSpinner(size: 14) }
                        Text(L("زامن الحين")).font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.red, in: Capsule())
                }
                .buttonStyle(FlatPressStyle())
                .disabled(trakt.syncing)
                .accessibilityIdentifier("trakt.sync")
                Button(L("قطع الاتصال")) { trakt.disconnect() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("trakt.disconnect")
            }
        }
    }

    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.language.locale
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}
