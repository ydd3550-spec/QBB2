import SwiftUI
import UIKit
import QBKit

/// Outside players (item 38). The link is handed over with each player's own URL scheme; the app asks iOS whether
/// the player is installed (every scheme is listed in LSApplicationQueriesSchemes).
///
/// Lenna: it has no public documentation for its scheme; `lenna://x-callback-url/play?url=` is the form used by
/// community scripts that open Lenna from other apps (not confirmed by its developer).
enum ExternalPlayer: String, CaseIterable, Identifiable {
    case lenna, infuse, vlc, outplayer, vidhub, senplayer

    var id: String { rawValue }

    var name: String {
        switch self {
        case .lenna: "Lenna"
        case .infuse: "Infuse"
        case .vlc: "VLC"
        case .outplayer: "Outplayer"
        case .vidhub: "VidHub"
        case .senplayer: "SenPlayer"
        }
    }

    /// The scheme iOS is asked about.
    var scheme: String {
        switch self {
        case .lenna: "lenna"
        case .infuse: "infuse"
        case .vlc: "vlc-x-callback"
        case .outplayer: "outplayer"
        case .vidhub: "vidhub"
        case .senplayer: "senplayer"
        }
    }

    /// Its App Store id (the page for the players not installed, and its icon: QBB2-16).
    var appStoreID: String {
        switch self {
        case .lenna: "6502967807"
        case .infuse: "1136220934"
        case .vlc: "650377962"
        case .outplayer: "1449923287"
        case .vidhub: "1659622164"
        case .senplayer: "6443975850"
        }
    }

    /// App Store page (itms-apps), for the players not installed.
    var store: URL? { URL(string: "itms-apps://apps.apple.com/app/id\(appStoreID)") }

    /// The link that opens this stream in the player; the subtitle file goes along where the player takes one.
    func url(stream: URL, subtitle: URL? = nil) -> URL? {
        guard let s = stream.scheme?.lowercased(), s == "http" || s == "https" else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?+#")
        guard let enc = stream.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let sub = subtitle?.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)
        switch self {
        case .lenna: return URL(string: "lenna://x-callback-url/play?url=\(enc)")
        case .infuse: return URL(string: "infuse://x-callback-url/play?url=\(enc)" + (sub.map { "&sub=\($0)" } ?? ""))
        case .vlc: return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(enc)" + (sub.map { "&sub=\($0)" } ?? ""))
        case .outplayer: return URL(string: "outplayer://\(stream.absoluteString)")
        case .vidhub: return URL(string: "vidhub://x-callback-url/play?url=\(enc)")
        case .senplayer: return URL(string: "senplayer://x-callback-url/play?url=\(enc)")
        }
    }

    @MainActor var installed: Bool {
        guard let u = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(u)
    }
}

@MainActor
enum ExternalPlayers {
    /// The name shown in Settings for his choice ("" = the app's own).
    static func name(_ id: String) -> String {
        ExternalPlayer(rawValue: id)?.name ?? L("مشغّل التطبيق")
    }

    /// His default outside player when it is still installed; a player deleted since falls back to the app's own
    /// player silently and the setting is reset (item 38).
    static var preferred: ExternalPlayer? {
        guard let p = ExternalPlayer(rawValue: PlaybackPrefs.shared.externalPlayer) else { return nil }
        if p.installed { return p }
        PlaybackPrefs.shared.externalPlayer = ""
        return nil
    }

    /// Opens the stream in that player. False when it could not be handed over.
    @discardableResult
    static func open(_ p: ExternalPlayer, stream: URL, subtitle: URL? = nil) -> Bool {
        guard let u = p.url(stream: stream, subtitle: subtitle), p.installed else { return false }
        UIApplication.shared.open(u)
        return true
    }
}

/// The outside players page (from Settings): installed players first (tap = his default), the others greyed below
/// with "تحميل" to their App Store page. "مشغّل التطبيق" is always first.
struct ExternalPlayersPage: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @State private var shown = false

    var body: some View {
        let installed = ExternalPlayer.allCases.filter(\.installed)
        let missing = ExternalPlayer.allCases.filter { !$0.installed }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                CircleButton(icon: "chevron.backward", size: 36, solid: true) { app.showPlayers = false }
                    .accessibilityLabel(L("رجوع"))
                    .accessibilityIdentifier("players.back")
                Text(L("المشغّل")).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 56)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("زر التشغيل يفتح المشغّل اللي تختاره هنا."))
                        .font(Typo.secondary())
                        .foregroundStyle(Theme.text2)
                        .padding(.bottom, 8)
                    choice(title: L("مشغّل التطبيق"), on: prefs.externalPlayer.isEmpty, id: "players.internal") { prefs.externalPlayer = "" }
                    ForEach(installed) { p in
                        choice(title: p.name, on: prefs.externalPlayer == p.rawValue, id: "players.\(p.rawValue)", player: p) {
                            prefs.externalPlayer = p.rawValue
                        }
                    }
                    if !missing.isEmpty {
                        Text(L("غير مثبّت"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text3)
                            .padding(.top, 14)
                        ForEach(missing) { p in
                            HStack(spacing: 12) {
                                ServiceLogo(url: nil, letter: p.name, size: 30, appStoreID: p.appStoreID)
                                    .opacity(0.6)
                                Text(p.name).font(Typo.rowTitle()).foregroundStyle(Theme.text3)
                                Spacer()
                                Button {
                                    Haptics.press()
                                    if let u = p.store { UIApplication.shared.open(u) }
                                } label: {
                                    Text(L("تحميل"))
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 14)
                                        .frame(height: 30)
                                        .background(Color.white, in: Capsule())
                                }
                                .buttonStyle(FlatPressStyle(haptic: false))
                                .accessibilityIdentifier("players.get.\(p.rawValue)")
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 52)
                            .background(Theme.layer2.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .screenID("players.page")
    }

    private func choice(title: String, on: Bool, id: String, player: ExternalPlayer? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 12) {
                // QBB2-16: the player's own App Store icon at the start of its row.
                if let player { ServiceLogo(url: nil, letter: player.name, size: 30, appStoreID: player.appStoreID) }
                Text(title).font(Typo.rowTitle())
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)) }
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(on ? Color.white : Theme.layer2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
    }
}
