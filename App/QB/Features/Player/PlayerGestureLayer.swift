import SwiftUI
import UIKit
import MediaPlayer
import AVFoundation
import QBKit

// MARK: - QBB2-22: brightness and volume from the film's gestures

/// The screen's brightness (given back when the player closes, shrinks or goes to the background) and the
/// phone's volume through a hidden system volume slider (its presence on screen keeps the system's volume HUD away;
/// our own glass indicator shows the level instead).
@MainActor
enum SystemLevels {
    private static var originalBrightness: CGFloat?
    private static weak var volumeView: MPVolumeView?
    /// The level set during this drag (the system's reading lags a little behind a slider change).
    private static var dragVolume: Double?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    static var brightness: Double { Double(screen?.brightness ?? 0.5) }

    static func setBrightness(_ v: Double) {
        guard let s = screen else { return }
        if originalBrightness == nil { originalBrightness = s.brightness }
        s.brightness = CGFloat(v)
    }

    /// His own brightness comes back (nothing when the gesture was not used).
    static func restoreBrightness() {
        guard let o = originalBrightness else { return }
        originalBrightness = nil
        screen?.brightness = o
    }

    static func attach(_ v: MPVolumeView) { volumeView = v }

    static var volume: Double { dragVolume ?? Double(AVAudioSession.sharedInstance().outputVolume) }

    static func setVolume(_ v: Double) {
        dragVolume = v
        guard let slider = volumeView?.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = Float(v)
    }

    static func volumeDragEnded() { dragVolume = nil }
}

/// The system volume slider, kept on screen almost invisible and untouchable (not hidden: a hidden one lets the
/// system HUD show again).
struct HiddenVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.isUserInteractionEnabled = false
        v.alpha = 0.011
        // QBB2-72: the slider's knob was faintly visible as a white dot in the middle of dark scenes: no knob image,
        // no track, and the view itself sits off screen (still in the window, so the system volume HUD stays away).
        v.setVolumeThumbImage(UIImage(), for: .normal)
        v.setMinimumVolumeSliderImage(UIImage(), for: .normal)
        v.setMaximumVolumeSliderImage(UIImage(), for: .normal)
        SystemLevels.attach(v)
        return v
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

// MARK: - QBB2-22: the gestures on the film

/// Taps (one shows / hides the controls, two on a side seek ∓/±10 s with a soft ripple), pinch (fill / fit), and one
/// drag decided once by PlayerGestures: sideways scrubs with a time bubble, up/down on the left is brightness, on the
/// right volume, down in the middle shrinks the player. The timeline runs left → right in Arabic too (Apple TV).
/// The controls, the scrubber and the lists sit above this layer and keep their own touches.
struct PlayerGestureLayer: View {
    @ObservedObject var player: PlayerController
    /// A tap on a side (-1 left, 1 right); answers true when it was a double tap (a seek).
    let onTap: (Int) -> Bool
    /// A drag took over (the controls must not hide under it) / it is over.
    let onBegin: () -> Void
    let onEnd: () -> Void
    /// The shrink-down pull, 0 ... 1 (the player's picture follows it); 0 again when let go short.
    let onPull: (Double) -> Void
    let onMinimize: () -> Void

    @State private var kind: PlayerGestures.Kind = .none
    @State private var decided = false
    @State private var startLevel: Double = 0
    @State private var startTime: Double = 0
    @State private var hud: LevelHUD.Reading?
    @State private var hudHide: Task<Void, Never>?
    @State private var scrubTo: Double?
    @State private var pinching = false
    @State private var ripples: [SeekRipple.Item] = []
    @State private var rippleCount = 0
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                HStack(spacing: 0) {
                    side(-1, size: g.size)
                    side(1, size: g.size)
                }
                ForEach(ripples) { r in
                    SeekRipple(item: r, size: g.size)
                        .allowsHitTesting(false)
                }
                if let hud {
                    LevelHUD(reading: hud)
                        .position(x: g.size.width / 2, y: max(60, g.size.height * 0.24))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if let t = scrubTo {
                    ScrubBubble(target: t, delta: t - startTime, duration: player.duration,
                                part: player.segments?.part(at: t, duration: player.duration))
                        .position(x: g.size.width / 2, y: max(70, g.size.height * 0.26))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(dragGesture(size: g.size))
            // QBB2-13: pinch out fills the screen, pinch in fits the whole picture (taps keep working). QBB2-22: a
            // pinch also cancels any one-finger drag that started with it.
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { _ in
                        if !pinching {
                            pinching = true
                            cancelDrag()
                        }
                    }
                    .onEnded { v in
                        if v.magnification > 1.15 { player.setFill(true) } else if v.magnification < 0.87 { player.setFill(false) }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            pinching = false
                        }
                    }
            )
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
        .animation(Motion.fade, value: hud == nil)
        .animation(Motion.fade, value: scrubTo == nil)
        .onChange(of: touching) { _, now in
            // The system took the touch away (no onEnded): nothing is left half done.
            // Checked a moment later, so a normal end (onEnded) always wins.
            guard !now else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                if !touching, decided { cancelDrag() }
            }
        }
    }

    private func side(_ dir: Int, size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                if onTap(dir) { addRipple(dir) }
            }
    }

    // MARK: drag

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { v in changed(v, size: size) }
            .onEnded { v in ended(v, size: size) }
    }

    private func changed(_ v: DragGesture.Value, size: CGSize) {
        guard !pinching else { return }
        let dx = Double(v.translation.width)
        let dy = Double(v.translation.height)
        let h = Double(size.height)
        if !decided {
            guard let k = PlayerGestures.kind(startX: Double(v.startLocation.x), startY: Double(v.startLocation.y),
                                              width: Double(size.width), height: h, dx: dx, dy: dy) else { return }
            decided = true
            kind = k
            switch k {
            case .brightness:
                startLevel = SystemLevels.brightness
                onBegin()
            case .volume:
                startLevel = SystemLevels.volume
                onBegin()
            case .scrub:
                guard player.duration > 0 else { kind = .none; return }
                startTime = player.clock.time
                Haptics.tick()
                onBegin()
            case .minimize:
                onBegin()
            case .none:
                return
            }
        }
        switch kind {
        case .brightness:
            let l = PlayerGestures.level(start: startLevel, dy: dy, height: h)
            SystemLevels.setBrightness(l)
            show(LevelHUD.Reading(volume: false, level: l))
        case .volume:
            let l = PlayerGestures.level(start: startLevel, dy: dy, height: h)
            SystemLevels.setVolume(l)
            show(LevelHUD.Reading(volume: true, level: l))
        case .scrub:
            scrubTo = PlayerGestures.scrubTarget(start: startTime, dx: dx, width: Double(size.width), duration: player.duration)
        case .minimize:
            onPull(PlayerGestures.minimizeProgress(dy: dy))
        case .none:
            break
        }
    }

    private func ended(_ v: DragGesture.Value, size: CGSize) {
        guard decided else { return }
        let k = kind
        decided = false
        kind = .none
        switch k {
        case .scrub:
            if let t = scrubTo, !pinching {
                Haptics.tick()
                player.seek(to: t)
            }
            scrubTo = nil
        case .minimize:
            if !pinching, PlayerGestures.minimizeCommit(dy: Double(v.translation.height), velocity: Double(v.velocity.height)) {
                onMinimize()
            } else {
                onPull(0)
            }
        case .volume:
            SystemLevels.volumeDragEnded()
            hideHUDSoon()
        case .brightness:
            hideHUDSoon()
        case .none:
            break
        }
        onEnd()
    }

    /// A drag left half way (a pinch joined in, the system took the touch): no seek, no shrink.
    private func cancelDrag() {
        guard decided else { return }
        let k = kind
        decided = false
        kind = .none
        scrubTo = nil
        if k == .minimize { onPull(0) }
        if k == .volume { SystemLevels.volumeDragEnded() }
        hideHUDSoon()
        onEnd()
    }

    private func show(_ r: LevelHUD.Reading) {
        hudHide?.cancel()
        hud = r
    }

    private func hideHUDSoon() {
        hudHide?.cancel()
        hudHide = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            hud = nil
        }
    }

    // MARK: double-tap ripple

    private func addRipple(_ dir: Int) {
        rippleCount += 1
        let item = SeekRipple.Item(id: rippleCount, side: dir)
        ripples.append(item)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            ripples.removeAll { $0.id == item.id }
        }
    }
}

// MARK: - pieces

/// The small Liquid Glass level pill for brightness / volume.
struct LevelHUD: View {
    struct Reading: Equatable {
        let volume: Bool
        let level: Double
    }

    let reading: Reading

    private var icon: String {
        let l = reading.level
        if reading.volume {
            if l <= 0.001 { return "speaker.slash.fill" }
            if l < 0.34 { return "speaker.wave.1.fill" }
            if l < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
        return l < 0.5 ? "sun.min.fill" : "sun.max.fill"
    }

    var body: some View {
        let barWidth: CGFloat = 120
        let filled: CGFloat = barWidth * CGFloat(min(1, max(0, reading.level)))
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .contentTransition(.identity)
                .frame(width: 22)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(width: barWidth, height: 5)
                Capsule().fill(Color.white).frame(width: filled, height: 5)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .glassSurface(Capsule(), style: .player) { PlayerChrome.glass(Capsule()) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.volume ? L("مستوى الصوت") : L("السطوع"))
        .accessibilityValue("\(Int((reading.level * 100).rounded()))")
        .accessibilityIdentifier("player.gestureHUD")
    }
}

/// The time bubble while scrubbing on the film: the second it points at, how far from where he started, the part
/// of the episode (intro, recap, end credits) and a thin bar of the whole film. No picture preview: VLC can only
/// give a frame of what it is drawing now (a second player for previews would read the same link twice).
struct ScrubBubble: View {
    let target: Double
    let delta: Double
    let duration: Double
    let part: EpisodeSegments.Part?

    var body: some View {
        let barWidth: CGFloat = 170
        let frac: Double = duration > 0 ? min(1, max(0, target / duration)) : 0
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(PlaybackServices.clock(target))
                    .font(Typo.mono(20))
                    .foregroundStyle(.white)
                Text(PlayerGestures.deltaLabel(delta))
                    .font(Typo.mono(13))
                    .foregroundStyle(Theme.text2)
            }
            if let part {
                Text(Self.name(part))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(width: barWidth, height: 3)
                Capsule().fill(Color.white).frame(width: barWidth * CGFloat(frac), height: 3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), style: .player) {
            PlayerChrome.glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlaybackServices.clock(target))
        .accessibilityValue(PlayerGestures.deltaLabel(delta))
        .accessibilityIdentifier("player.scrubBubble")
    }

    static func name(_ p: EpisodeSegments.Part) -> String {
        switch p {
        case .intro: return L("المقدمة")
        case .recap: return L("الملخص")
        case .credits: return L("شارة النهاية")
        }
    }
}

/// The soft ripple of a double tap on a side, with the 10 s it jumped (Reduce Motion: a fade only).
struct SeekRipple: View {
    struct Item: Identifiable, Equatable {
        let id: Int
        let side: Int
    }

    let item: Item
    let size: CGSize
    @State private var go = false

    var body: some View {
        let reduce = Motion.reduceMotion
        let d: CGFloat = size.height * 0.8
        let back = item.side < 0
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: d, height: d)
                .scaleEffect(reduce ? 1 : (go ? 1.12 : 0.6))
                .opacity(go ? 0 : 1)
            HStack(spacing: 4) {
                if back { Image(systemName: "backward.fill") }
                Text(verbatim: "10")
                if !back { Image(systemName: "forward.fill") }
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .opacity(go ? 0 : 1)
        }
        .position(x: back ? size.width * 0.2 : size.width * 0.8, y: size.height / 2)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: reduce ? 0.35 : 0.6)) { go = true }
        }
    }
}
