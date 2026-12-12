import SwiftUI
import UIKit
import QBKit
import Network

// Audit 9: the network pill, its card, the reload button and the link watcher, moved unchanged from PlayerScreen.swift (pure move).

/// QBB2-55: the network pill, read at a glance with almost no words: the connection's own symbol (Wi-Fi arcs, or
/// cell bars on mobile data) filled by how well the film arrives and coloured green / yellow / red, then the
/// download speed ("2.4 MB/s") and how much film is loaded ahead ("محمّل 1:23"). QBB2-61: no bare marks (no "·",
/// arrow, "ث" or ↻); a tap opens a small card that says each thing in words (speed, loaded up to, connection, data
/// used). Reloading is its own button beside it (`ReloadSourceButton`).
struct NetworkPill: View {
    let speed: Double?
    let ahead: Double?
    let warn: Bool
    let link: PlayerLinkWatch.Kind
    /// Read by the card only while it is open (never observed by the pill).
    let player: PlayerController
    /// The card opened (true) or closed (false): the controls stay up while it is open.
    var onCard: (Bool) -> Void = { _ in }
    @State private var card = false

    enum Quality: Equatable { case unknown, good, slow, stalled }

    /// 0 ... 1 (bars filled) and the colour, from the speed and what is loaded ahead. A full buffer lets the speed
    /// drop to 0 on purpose, so enough film ahead alone counts as good.
    static func signal(speed: Double?, ahead: Double?, warn: Bool) -> (level: Double, quality: Quality) {
        if speed == nil && ahead == nil { return (0, .unknown) }
        if warn { return (0.25, .stalled) }
        let mb = (speed ?? 0) / 1_048_576
        let a = ahead ?? 0
        let bySpeed: Double = mb >= 2 ? 1 : mb >= 0.8 ? 0.75 : mb >= 0.25 ? 0.5 : mb > 0.02 ? 0.25 : 0
        let byAhead: Double = a >= 60 ? 1 : a >= 20 ? 0.75 : a >= 8 ? 0.5 : a >= 2 ? 0.25 : 0
        let level = max(bySpeed, byAhead)
        return (level, level >= 0.75 ? .good : level >= 0.5 ? .slow : .stalled)
    }

    /// Loaded-ahead seconds as a clock: "0:45", "12:05", "1:02:10" (Western digits).
    static func aheadText(_ seconds: Double?) -> String? {
        guard let v = seconds, v.isFinite, v >= 0 else { return nil }
        let t = Int(v.rounded())
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private static func color(_ q: Quality) -> Color {
        switch q {
        case .unknown: Theme.text2
        case .good: Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
        case .slow: Color(red: 255 / 255, green: 204 / 255, blue: 0)
        case .stalled: Color(red: 255 / 255, green: 69 / 255, blue: 58 / 255)
        }
    }

    var body: some View {
        let sig = Self.signal(speed: speed, ahead: ahead, warn: warn)
        let speedText = NetworkMeter.speedText(speed)
        let aheadText = Self.aheadText(ahead)
        Button {
            Haptics.press()
            card = true
            onCard(true)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: link == .cellular ? "cellularbars" : "wifi", variableValue: sig.level)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Self.color(sig.quality))
                    .animation(.easeInOut(duration: 0.45), value: sig.quality)
                    .animation(.easeInOut(duration: 0.3), value: sig.level)
                Text(verbatim: speedText)
                    .font(Typo.mono(12))
                if let aheadText {
                    Text(L("محمّل %@", aheadText))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.text2)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .glassSurface(Capsule(), style: .player, interactive: true) { PlayerChrome.glass(Capsule()) }
            .environment(\.layoutDirection, .leftToRight)
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(L("الشبكة"))
        .accessibilityValue(L("السرعة") + " " + speedText + (aheadText.map { "، " + L("محمّل %@", $0) } ?? ""))
        .accessibilityIdentifier("player.network")
        // The system popover: Liquid Glass of its own on iOS 26 (nothing glass inside it).
        .popover(isPresented: $card, arrowEdge: .top) {
            NetworkCard(player: player, link: link)
                .presentationCompactAdaptation(.popover)
        }
        .onChange(of: card) { _, open in if !open { onCard(false) } }
    }
}

/// QBB2-61: the network card: each reading on its own line with its name, refreshed once a second while open.
struct NetworkCard: View {
    let player: PlayerController
    let link: PlayerLinkWatch.Kind

    /// "245 MB", "1.24 GB", "820 KB" (Western digits).
    static func bytesText(_ b: Int64) -> String {
        let v = Double(max(0, b))
        if v >= 1_073_741_824 { return String(format: "%.2f GB", v / 1_073_741_824) }
        if v >= 1_048_576 { return "\(Int((v / 1_048_576).rounded())) MB" }
        return "\(Int((v / 1024).rounded())) KB"
    }

    private var linkName: String {
        switch link {
        case .wifi: L("واي فاي")
        case .cellular: L("بيانات الجوال")
        case .other: L("شبكة")
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let ahead = player.netAhead
            VStack(alignment: .leading, spacing: 10) {
                row(L("السرعة"), NetworkMeter.speedText(player.netSpeed), id: "net.speed")
                row(L("محمّل لين"), ahead.map { PlaybackServices.clock(player.time + $0) } ?? "-", id: "net.loadedTo")
                row(L("الاتصال"), linkName, id: "net.link")
                row(L("المستهلك"), Self.bytesText(player.dataUsed), id: "net.used")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: 220)
        }
        .screenID("player.networkCard")
    }

    private func row(_ name: String, _ value: String, id: String) -> some View {
        HStack(spacing: 12) {
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// QBB2-55: opens the same link again cleanly at the same second (frozen picture, no sound, subtitles off, black
/// screen); it never changes the source. Its own small glass circle beside the network pill (never inside it). While
/// it works the only ring is the one in the big play button.
struct ReloadSourceButton: View {
    let busy: Bool
    let action: () -> Void

    var body: some View {
        PlayerRoundButton(icon: "arrow.clockwise", size: 32, label: L("أعد تحميل المصدر")) { action() }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)
            .accessibilityIdentifier("player.reload")
    }
}

/// QBB2-55: Wi-Fi or mobile data, for the network pill's symbol. Its own path monitor on a background queue,
/// running only while the player is on screen; published on the main thread and only when the kind changes.
@MainActor
final class PlayerLinkWatch: ObservableObject {
    enum Kind: Equatable, Sendable { case wifi, cellular, other }

    @Published private(set) var kind: Kind = .wifi
    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "qb.player.link", qos: .utility)

    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let k: Kind = path.usesInterfaceType(.wifi) ? .wifi : path.usesInterfaceType(.cellular) ? .cellular : .other
            Task { @MainActor [weak self] in
                guard let self, self.kind != k else { return }
                self.kind = k
            }
        }
        m.start(queue: queue)
        monitor = m
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
