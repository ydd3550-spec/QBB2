import SwiftUI
import UIKit
import QBKit

/// QBB2-22: the film keeps playing in a small floating window while he browses. Swiping down on the film (or the
/// ⌄ button) hands the running PlayerController here - same engine, same link, same second, nothing reopened - and
/// the full player closes. A tap opens it full again (the full player takes the same controller back); × or a
/// throw off the side closes it and keeps its second.
@MainActor
final class PlayerSession: ObservableObject {
    static let shared = PlayerSession()

    /// The film playing in the mini player.
    @Published private(set) var mini: PlayerController?
    @Published var corner: MiniPlayerDock.Corner {
        didSet { UserDefaults.standard.set(corner.rawValue, forKey: Self.cornerKey) }
    }
    /// The controller on its way back to the full player (taken by PlayerScreen's init, never published).
    private var handoff: PlayerController?
    private static let cornerKey = "player.miniCorner"

    private init() {
        corner = MiniPlayerDock.Corner(rawValue: UserDefaults.standard.string(forKey: Self.cornerKey) ?? "") ?? .trailing
    }

    func isMini(_ p: PlayerController) -> Bool { mini === p }

    /// The full player shrinks: this controller plays on here.
    func minimize(_ p: PlayerController) {
        if let old = mini, old !== p { old.close() }
        handoff = nil
        mini = p
    }

    /// Tap on the mini player: the full player opens on the same controller.
    func expand(_ app: AppState) {
        guard let p = mini else { return }
        handoff = p
        mini = nil
        app.playback = p.request
    }

    /// Called from PlayerScreen's init (inside its StateObject's autoclosure, once): the controller to show. The one
    /// handed back by expand(), or the mini one when the same episode / film is opened again; any other mini film
    /// is closed (one film at a time) - its published change is made after this view update.
    func take(_ request: PlaybackRequest) -> PlayerController? {
        if let h = handoff {
            handoff = nil
            if h.request.id == request.id { return h }
            h.close()
        }
        guard let m = mini else { return nil }
        if m.request.key == request.key, m.phase == .playing {
            DispatchQueue.main.async { [weak self] in
                if self?.mini === m { self?.mini = nil }
            }
            return m
        }
        DispatchQueue.main.async { [weak self] in
            if self?.mini === m { self?.close() }
        }
        return nil
    }

    /// × / thrown away: the second is kept (PlayerController.close saves it).
    func close() {
        guard let p = mini else { return }
        mini = nil
        p.close()
        AudioSession.shared.onInterruption = nil
        AudioSession.shared.onOutputLost = nil
    }
}

/// The floating window itself, laid over the whole app above the tab bar (RootView puts it there).
struct MiniPlayerHost: View {
    @ObservedObject private var session = PlayerSession.shared

    var body: some View {
        if let p = session.mini {
            MiniPlayerView(player: p, clock: p.clock)
                .transition(Motion.reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
        }
    }
}

private struct MiniPlayerView: View {
    @ObservedObject var player: PlayerController
    @ObservedObject var clock: PlayerClock
    @EnvironmentObject private var app: AppState
    @ObservedObject private var session = PlayerSession.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = min(220, g.size.width * 0.54)
            let h: CGFloat = (w * 9 / 16).rounded()
            let x: CGFloat = session.corner == .leading ? 12 + w / 2 : g.size.width - 12 - w / 2
            // Above the floating tab bar (60 pt + its margin).
            let y: CGFloat = g.size.height - 84 - h / 2
            window(width: w, height: h)
                .position(x: x + drag.width, y: y + min(0, drag.height) + max(0, drag.height) * 0.3)
                .gesture(move(screen: g.size, width: w))
        }
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: scenePhase) { _, p in
            switch p {
            case .background: player.background()
            case .active: player.foreground()
            default: player.savePosition(flush: true)
            }
        }
        .onChange(of: app.trailer?.id) { _, t in
            // A trailer with sound opened over the app: the mini film pauses for it.
            if t != nil, player.isPlaying { player.togglePlay() }
        }
        .onChange(of: player.handedOff) { _, gone in
            if gone { session.close() }
        }
    }

    private func window(width w: CGFloat, height h: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            Color.black
            EngineSurface(container: player.container)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            LinearGradient(colors: [.black.opacity(0.45), .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            // Tap anywhere on the picture: full screen again.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    Haptics.press()
                    session.expand(app)
                }
                .accessibilityElement()
                .accessibilityLabel(L("تكبير"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("mini.expand")
            VStack(spacing: 0) {
                HStack {
                    miniButton(icon: player.ended ? "arrow.counterclockwise" : (player.isPlaying ? "pause.fill" : "play.fill"),
                               label: player.isPlaying ? L("إيقاف مؤقت") : L("تشغيل"), id: "mini.playPause") {
                        player.togglePlay()
                    }
                    Spacer()
                    miniButton(icon: "xmark", label: L("إغلاق"), id: "mini.close") {
                        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.snappy) { session.close() }
                    }
                }
                .padding(6)
                Spacer(minLength: 0)
                MiniBufferRing(live: player.live, switching: player.phase == .switching)
                progress
            }
        }
        .frame(width: w, height: h)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: Theme.hair))
        .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mini.player")
    }

    private var progress: some View {
        let d = player.duration
        let frac: Double = d > 0 ? min(1, max(0, clock.time / d)) : 0
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(Theme.accent).frame(width: g.size.width * CGFloat(frac))
            }
        }
        .frame(height: 3)
        .allowsHitTesting(false)
    }

    private func miniButton(icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.identity)
                .frame(width: 30, height: 30)
                .glassSurface(Circle(), style: .player, interactive: true) { PlayerChrome.glass(Circle()) }
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// Drag it around; let go and it settles in the nearer lower corner, or thrown off a side it closes.
    private func move(screen: CGSize, width w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in drag = v.translation }
            .onEnded { v in
                let endX = Double(v.location.x)
                let vx = Double(v.velocity.width)
                let sw = Double(screen.width)
                if MiniPlayerDock.dismisses(endX: endX, velocityX: vx, width: sw, miniWidth: Double(w)) {
                    Haptics.tick()
                    withAnimation(Motion.reduceMotion ? Motion.fade : .easeOut(duration: 0.2)) {
                        drag = CGSize(width: vx < 0 ? -screen.width : screen.width, height: drag.height)
                    }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        session.close()
                        drag = .zero
                    }
                    return
                }
                let corner = MiniPlayerDock.corner(endX: endX, velocityX: vx, width: sw)
                withAnimation(Motion.reduceMotion ? Motion.fade : .spring(response: 0.35, dampingFraction: 0.82)) {
                    session.corner = corner
                    drag = .zero
                }
            }
    }
}

/// Audit fix 2: the mini player's ring, observed on its own for the stall flag (PlayerLive).
struct MiniBufferRing: View {
    @ObservedObject var live: PlayerLive
    let switching: Bool

    var body: some View {
        if live.buffering || switching {
            RingSpinner(size: 18)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
        }
    }
}
