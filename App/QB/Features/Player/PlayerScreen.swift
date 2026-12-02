import SwiftUI
import UIKit
import QBKit

/// The player: the preparing screen first, then the film in landscape with clean controls.
struct PlayerScreen: View {
    let request: PlaybackRequest
    @EnvironmentObject private var app: AppState
    @StateObject private var player: PlayerController
    @Environment(\.scenePhase) private var scenePhase
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var showAudio = false
    @State private var scrub: Double?
    @State private var rippleSide = 0
    @State private var rippleID = 0
    @State private var leaving = false

    init(request: PlaybackRequest) {
        self.request = request
        _player = StateObject(wrappedValue: PlayerController(request: request))
    }

    private var preparing: Bool { player.phase != .playing && player.phase != .stopped }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(view: player.container)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if player.phase == .playing {
                gestureLayer
                if player.buffering {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .allowsHitTesting(false)
                }
                if controls {
                    controlsLayer
                        .transition(.opacity)
                }
                if showAudio {
                    audioSheet
                        .transition(Motion.reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
                }
            }
            if player.phase == .stopped {
                stoppedCard
                    .transition(.opacity)
            }
            if preparing {
                PreparingView(request: request, player: player,
                              onClose: close, onSources: openSources,
                              onRetry: { player.retry(addons: app.addons.enabled, tmdb: app.tmdb) })
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.5), value: preparing)
        .animation(Motion.fade, value: controls)
        .animation(Motion.fade, value: showAudio)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if !app.addons.enabled.isEmpty { Orientation.set(.landscape) }
            player.start(addons: app.addons.enabled, tmdb: app.tmdb)
        }
        .onDisappear {
            player.close()
            Orientation.set(.portrait)
        }
        .onChange(of: scenePhase) { _, p in
            if p != .active { player.background() }
        }
        .onChange(of: player.phase) { _, p in
            if p == .playing {
                controls = true
                scheduleHide()
            }
        }
        .onChange(of: player.isPlaying) { _, playing in
            if playing { scheduleHide() } else { hideTask?.cancel(); controls = true }
        }
        .screenID("player.screen")
    }

    // MARK: leaving

    private func close() {
        guard !leaving else { return }
        leaving = true
        player.close()
        Orientation.set(.portrait)
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            app.playback = nil
        }
    }

    private func openSources() {
        guard !leaving else { return }
        leaving = true
        player.close()
        Orientation.set(.portrait)
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            app.playback = nil
            try? await Task.sleep(nanoseconds: 450_000_000)
            app.showSources = true
        }
    }

    // MARK: controls visibility

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, player.isPlaying, !showAudio, scrub == nil else { return }
            controls = false
        }
    }

    private func toggleControls() {
        controls.toggle()
        if controls { scheduleHide() }
    }

    // MARK: gestures: tap shows or hides the controls, double tap on a side jumps 10 s (physical sides)

    private var gestureLayer: some View {
        HStack(spacing: 0) {
            side(-1)
            side(1)
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
        .overlay {
            if rippleSide != 0 {
                HStack {
                    if rippleSide > 0 { Spacer() }
                    Image(systemName: rippleSide > 0 ? "goforward.10" : "gobackward.10")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(Color.white.opacity(0.14), in: Circle())
                        .padding(.horizontal, 72)
                        .id(rippleID)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    if rippleSide < 0 { Spacer() }
                }
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(false)
            }
        }
        .animation(Motion.fade, value: rippleID)
    }

    private func side(_ dir: Int) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                Haptics.press()
                player.skip(Double(dir) * 10)
                rippleSide = dir
                rippleID += 1
                let id = rippleID
                Task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if rippleID == id { rippleSide = 0 }
                }
            }
            .onTapGesture(count: 1) { toggleControls() }
    }

    // MARK: controls

    private var controlsLayer: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).frame(height: 160)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                Scrubber(time: player.time, duration: player.duration, scrub: $scrub) { t in
                    player.seek(to: t)
                    scheduleHide()
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 8)

            transport
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            PlayerRoundButton(icon: "xmark", size: 40, label: L("إغلاق")) { close() }
                .accessibilityIdentifier("player.close")
            VStack(alignment: .leading, spacing: 2) {
                Text(request.item.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let line = PreparingView.episodeLine(request) {
                    Text(line)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            Button {
                showAudio = true
                hideTask?.cancel()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 13, weight: .semibold))
                    Text(L("الصوت")).font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(PlayerChrome.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("player.audio")
        }
    }

    private var transport: some View {
        HStack(spacing: 56) {
            PlayerRoundButton(icon: "gobackward.10", size: 52, label: L("رجوع 10 ثواني")) {
                player.skip(-10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.back10")
            PlayerRoundButton(icon: player.isPlaying ? "pause.fill" : "play.fill", size: 72,
                              label: player.isPlaying ? L("إيقاف مؤقت") : L("تشغيل")) {
                player.togglePlay()
            }
            .accessibilityIdentifier("player.playPause")
            PlayerRoundButton(icon: "goforward.10", size: 52, label: L("تقديم 10 ثواني")) {
                player.skip(10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.fwd10")
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: audio sheet (beside the close button)

    private var audioSheet: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showAudio = false; scheduleHide() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("الصوت")).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    PlayerRoundButton(icon: "xmark", size: 30, label: L("إغلاق")) { showAudio = false; scheduleHide() }
                }
                if player.audioTracks.count <= 1 {
                    Text(L("هذا الملف فيه صوت واحد"))
                        .font(Typo.secondary())
                        .foregroundStyle(Theme.text2)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(player.audioTracks) { t in
                                let on = t.id == player.currentAudio
                                Button { player.selectAudio(t.id) } label: {
                                    HStack {
                                        Text(t.name)
                                            .font(.system(size: 15, weight: on ? .semibold : .regular))
                                            .lineLimit(1)
                                        Spacer()
                                        if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                                    }
                                    .foregroundStyle(on ? Color.black : Color.white)
                                    .padding(.horizontal, 14)
                                    .frame(height: 44)
                                    .background(on ? Color.white : Color.white.opacity(0.08),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }
            .padding(16)
            .frame(width: 340)
            .background(PlayerChrome.sheet, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .padding(.leading, 72)
            .padding(.top, 12)
            .screenID("player.audioSheet")
        }
    }

    // MARK: stopped after the reveal

    private var stoppedCard: some View {
        VStack(spacing: 12) {
            Text(L("توقف التشغيل"))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(L("ما قدرنا نكمل من أي مصدر. حفظنا مكانك وتقدر ترجع له."))
                .font(Typo.secondary())
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: L("رجوع"), height: 44) { close() }
                .frame(width: 180)
                .padding(.top, 4)
                .accessibilityIdentifier("player.stoppedBack")
        }
        .padding(24)
        .frame(maxWidth: 380)
        .background(PlayerChrome.sheet, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .screenID("player.stopped")
    }
}

/// Solid greys of the player chrome (never light glass over the picture).
enum PlayerChrome {
    static let fill = Color(white: 0.16)
    static let sheet = Color(white: 42 / 255)
}

/// Round control: solid dark grey, white symbol at full opacity, fine border. No scale (stays pixel sharp).
struct PlayerRoundButton: View {
    let icon: String
    var size: CGFloat = 52
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: (size * 0.4).rounded(), weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(PlayerChrome.fill, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.5))
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityLabel(label)
    }
}

/// Thin scrub bar: white played part, grows on touch, time bubble while dragging, one seek on release.
struct Scrubber: View {
    let time: Double
    let duration: Double
    @Binding var scrub: Double?
    let commit: (Double) -> Void

    var body: some View {
        let shown = scrub ?? time
        let frac = duration > 0 ? min(1, max(0, shown / duration)) : 0
        let active = scrub != nil
        VStack(spacing: 6) {
            GeometryReader { g in
                let w = g.size.width
                let h: CGFloat = active ? 8 : 4
                let knob: CGFloat = active ? 18 : 12
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25)).frame(height: h)
                    Capsule().fill(Color.white).frame(width: max(h, w * frac), height: h)
                    Circle().fill(Color.white).frame(width: knob, height: knob)
                        .offset(x: min(max(0, w * frac - knob / 2), w - knob))
                }
                .frame(width: w, height: 32)
                .contentShape(Rectangle())
                .overlay(alignment: .topLeading) {
                    if let s = scrub {
                        Text(PlaybackServices.clock(s))
                            .font(Typo.mono(13))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .fixedSize()
                            .offset(x: min(max(0, w * frac - 30), max(0, w - 70)), y: -30)
                            .allowsHitTesting(false)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard duration > 0, w > 0 else { return }
                            if scrub == nil { Haptics.tick() }
                            scrub = min(1, max(0, v.location.x / w)) * duration
                        }
                        .onEnded { _ in
                            if let s = scrub { commit(s) }
                            scrub = nil
                        }
                )
                .animation(Motion.snappy, value: active)
            }
            .frame(height: 32)
            HStack {
                Text(PlaybackServices.clock(shown))
                Spacer()
                Text("-" + PlaybackServices.clock(max(0, duration - shown)))
            }
            .font(Typo.mono(12))
            .foregroundStyle(Theme.text2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("شريط التقدم"))
        .accessibilityValue(PlaybackServices.clock(shown))
        .accessibilityIdentifier("player.scrubber")
    }
}

/// VLC draws into this view.
struct VideoSurface: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
