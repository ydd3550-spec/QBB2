import SwiftUI
import UIKit
import QBKit
import Network

/// The player: the preparing screen first, then the film in landscape with clean controls. Top: close and the title,
/// and the network pill (speed and seconds loaded; a tap reloads the same link at the same second). Bottom: the
/// subtitle, sound and sources buttons beside the time bar (item 2).
struct PlayerScreen: View {
    let request: PlaybackRequest
    @EnvironmentObject var app: AppState
    @StateObject var player: PlayerController
    @ObservedObject var subtitlePrefs = SubtitlePrefs.shared
    @ObservedObject var prefs = PlaybackPrefs.shared
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.layoutDirection) var direction
    @State var controls = true
    @State var hideTask: Task<Void, Never>?
    @State var panel: PlayerPanel?
    @State var scrub: Double?
    @State var backBounce = 0
    @State var fwdBounce = 0
    @State var lastTap: (side: Int, at: Date)?
    @State var leaving = false
    @State var audioButton: CGRect = .zero
    @State var subtitleButton: CGRect = .zero
    @State var settingsButton: CGRect = .zero
    /// QBB2-18 (TryBox): the screen lock - every control and gesture is off until he taps the lock again.
    @State var locked = false
    /// While locked, a tap shows the unlock button for a moment.
    @State var lockHint = false
    @State var lockHintTask: Task<Void, Never>?
    /// The subtitle language folder open in the list (nil = the folders).
    @State var subFolder: String?
    /// QBB2-19 (Liquid Glass UI Menu): the chips' glass and their lists' glass share ids here, so on iOS 26 a chip's
    /// glass pours into its list and back.
    @Namespace var glassNS
    /// QBB2-19: the option pairs in the lists (fit/fill, size, style, auto sync) travel as a lens.
    /// QBB2-55: Wi-Fi or mobile data for the network pill (watched only while the player is on screen).
    @StateObject var link = PlayerLinkWatch()
    @Namespace var choiceNS
    /// QBB2-22: how far the shrink-down pull has gone (0 ... 1); the picture follows the finger.
    @State var pull: Double = 0
    /// QBB2-31: the content-advisory card on screen (nil = hidden) and its show / hide timer.
    @State var advisory: ContentAdvisory?
    @State var advisoryTask: Task<Void, Never>?

    init(request: PlaybackRequest) {
        self.request = request
        // QBB2-22: back from the mini player (or the same film opened again while it plays there): the running
        // controller is taken back - nothing is reopened.
        _player = StateObject(wrappedValue: PlayerSession.shared.take(request) ?? PlayerController(request: request))
    }

    var preparing: Bool { player.phase != .playing && player.phase != .stopped }
    var listOpen: Bool { panel == .audio || panel == .subtitles || panel == .settings }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            EngineSurface(container: player.container)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            CinemaCalibrationLayer()   // QBB2-27 (item 94): night colours, when on in Settings
            if player.phase == .playing {
                // QBB2-22: the system volume slider, nearly invisible, so the volume gesture shows our pill only.
                HiddenVolumeView()
                    .frame(width: 1, height: 1)
                    .position(x: -40, y: -40)   // QBB2-72: off screen, never a dot over the film
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                gestureLayer
                LiveSubtitleOverlay(live: player.live, settings: subtitlePrefs.settings, raised: controls)
                    .allowsHitTesting(false)
                // QBB2-20: the sound-after-resume line is no longer drawn (it sat over the bottom chips); it stays in
                // the log and is only readable by the UI tests (a 1 pt clear element, never seen or touched).
                if let diag = player.audioDiagnostic {
                    Text(verbatim: diag)
                        .font(.system(size: 1))
                        .foregroundStyle(Color.clear)
                        .frame(width: 1, height: 1)
                        .clipped()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                        .accessibilityLabel(Text(verbatim: diag))
                        .accessibilityIdentifier("player.audioDiagnostic")
                }
                // QBB2-55: not while a reload runs - its one ring is in the play button (the controls stay up).
                PlayerBufferRing(live: player.live, hidden: controls || player.refreshing)
                if (controls || player.ended) && !locked {
                    controlsLayer
                        .transition(.opacity)
                }
                if locked {
                    lockedLayer
                        .transition(.opacity)
                }
                // QBB2-31: the content-advisory card, once at the start, in the leading top corner (right in Arabic).
                // With the controls up it sits under the top bar; it never covers a button and only its own card
                // takes a touch (a tap hides it).
                if let advisory, !locked, !listOpen, !player.ended {
                    ContentAdvisoryCard(advisory: advisory) { dismissAdvisory() }
                        // QBB2-62: lined up under the title (past the back button) when the controls are up.
                        .padding(.top, controls ? CGFloat(62) : CGFloat(16))
                        .padding(.leading, controls ? CGFloat(70) : CGFloat(24))
                        .padding(.trailing, 24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .transition(Motion.reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
                // QBB2-16: تخطي المقدمة / الحلقة الجاية (bottom-trailing; hidden while a list is open).
                PlayerSegmentsLayer(player: player, clock: player.clock, raised: controls || player.ended) { playNext() }
                    .opacity(listOpen || locked ? 0 : 1)
                    .allowsHitTesting(!listOpen && !locked)
                if listOpen {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closePanel() }
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        // Redesign: الصوت and الترجمة are one panel (Apple TV / Infuse): the audio tracks beside the
                        // subtitles, their sync and their look. `.audio` and `.subtitles` both show it (the one it
                        // was opened as only names its close button), so it stays the same view when he moves
                        // between them.
                        if panel == .audio || panel == .subtitles {
                            mediaPanel(anchor: subtitleButton, screen: g.size)
                        }
                        if panel == .settings {
                            trackList(kind: .settings, anchor: settingsButton, screen: g.size)
                        }
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                }
                .ignoresSafeArea()
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(listOpen)
            }
            if player.phase == .stopped {
                stoppedCard
                    .transition(.opacity)
            }
            if preparing {
                PreparingView(request: request, player: player,
                              onClose: close, onSources: openSources,
                              onOtherSource: { openPanel(.sources) },
                              onRetry: { player.retry(addons: app.addons.enabled, tmdb: app.tmdb) })
                    .transition(.opacity)
                    .zIndex(2)
            }
            if panel == .sources || panel == .download {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closePanel() }
                    .transition(.opacity)
                    .zIndex(3)
                    .accessibilityHidden(true)
                SourcesPanel(player: player, mode: panel == .download ? .download : .play, onClose: closePanel,
                             onPick: { row in picked(row) }, morph: panel == .sources ? glassNS : nil)
                    .transition(Motion.reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    .zIndex(4)
            }
        }
        // QBB2-20: no GlassEffectContainer around the whole player any more. Inside it, glass drawn as a BACKGROUND
        // (SiteGlass behind the preparing screen's status pill and buttons, the sources panel's glass behind its
        // rows) was composited by the container above the views in front of it, so those pills and the sources list
        // showed as empty glass; and every rotation / dismissal re-composed all of the screen's glass in one body
        // (the back button rotated to portrait, then the app hung). The lists and the side panel still are dark
        // Liquid Glass and still pour out of their chips; only the chip-to-list glass morph is gone.
        // QBB2-22: pulled down in the middle, the whole player shrinks toward the bottom with the finger (Reduce
        // Motion: it only dims). No clip here: the film runs past the safe area and must not be cut.
        .scaleEffect(Motion.reduceMotion ? 1 : CGFloat(1 - 0.3 * pull), anchor: .bottom)
        .opacity(Motion.reduceMotion ? 1 - 0.35 * pull : 1)
        .animation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.3), value: preparing)
        .animation(Motion.fade, value: controls)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            link.start()
            if !app.addons.enabled.isEmpty || request.direct != nil { Orientation.set(.landscape) }
            AudioSession.shared.onInterruption = { [weak p = player] began, resume in p?.interrupted(began: began, shouldResume: resume) }
            AudioSession.shared.onOutputLost = { [weak p = player] in p?.outputLost() }
            // QBB2-31: only a player started here (not one taken back from the mini player) may show the card.
            player.advisoryGate.opened(fresh: !player.didStart)
            if player.didStart {
                // QBB2-22: taken back from the mini player: it is already playing.
                controls = true
                scheduleHide()
            } else {
                player.start(addons: app.addons.enabled, tmdb: app.tmdb)
            }
        }
        .onDisappear {
            link.stop()
            advisoryTask?.cancel()
            SystemLevels.restoreBrightness()
            // QBB2-22: shrunk into the mini player: the film plays on there.
            if PlayerSession.shared.isMini(player) { return }
            player.close()
            AudioSession.shared.onInterruption = nil
            AudioSession.shared.onOutputLost = nil
            Orientation.set(.portrait)
        }
        .onChange(of: scenePhase) { _, p in
            switch p {
            case .background:
                SystemLevels.restoreBrightness()
                player.background()
            case .active: player.foreground()
            default: player.savePosition(flush: true)
            }
        }
        .onChange(of: player.refreshing) { _, r in
            if !r && controls { scheduleHide() }
        }
        .onChange(of: player.phase) { _, p in
            if p == .playing {
                controls = true
                scheduleHide()
                if panel == .sources { closePanel() }
                // QBB2-31: the first time this film plays after a fresh open (not after a switch or a return).
                if player.advisoryGate.playing(enabled: prefs.startAdvisory) { presentAdvisory() }
            }
        }
        // QBB2-32: «أختار بنفسي»: the sources list opens by itself and waits for his tap.
        .onChange(of: player.waitingForPick) { _, waiting in
            if waiting, panel == nil { openPanel(.sources) }
        }
        .onChange(of: player.handedOff) { _, gone in
            if gone { close() }
        }
        .onChange(of: player.isPlaying) { _, playing in
            if playing { scheduleHide() } else { hideTask?.cancel(); controls = true }
        }
        .screenID("player.screen")
        .accessibilityValue(player.tryLog.joined(separator: " | "))
    }

    // MARK: QBB2-31: content advisory

    /// Waits up to 3 s more for IMDb (asked since the preparing screen), then shows the card. QBB2-62: for exactly
    /// 3 s of it really being on screen (a list or the lock covering it does not count; a pause does not restart
    /// it), then it fades and never comes back for this film (the gate is used once per fresh open).
    func presentAdvisory() {
        advisoryTask?.cancel()
        advisoryTask = Task {
            guard let card = await player.advisory(wait: 3), !Task.isCancelled, player.phase == .playing, !leaving else { return }
            withAnimation(Motion.reduceMotion ? Motion.fade : .spring(response: 0.4, dampingFraction: 0.9)) { advisory = card }
            var shown = 0.0
            while shown < 3, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !locked, !listOpen, !player.ended { shown += 0.1 }
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { advisory = nil }
        }
    }

    func dismissAdvisory() {
        advisoryTask?.cancel()
        withAnimation(Motion.fade) { advisory = nil }
    }

    // MARK: leaving

    func close() {
        guard !leaving else { return }
        leaving = true
        player.close()
        Orientation.set(.portrait)
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            app.playback = nil
        }
    }

    func openSources() {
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

    /// A row picked in the sources panel. Playing: the panel slides away by itself, then the source loads (on the
    /// preparing screen, or behind the switching screen mid-film). Download: the download starts and the panel closes.
    func picked(_ row: SourceRow) {
        if panel == .download {
            DownloadManager.shared.start(item: request.details?.item ?? request.item, season: request.season, episode: request.episode,
                                         episodeName: request.episodeName, row: row)
            closePanel()
            return
        }
        closePanel()
        player.pick(row)
    }

    /// The next episode from the end card, or from "الحلقة الجاية" (QBB2-16): a downloaded copy when there is one,
    /// else the same source-choosing path as Play.
    func playNext() {
        guard let n = player.nextEpisode else { return }
        let next = DownloadManager.shared.playbackRequest(item: request.item, details: request.details, season: n.season,
                                                          episode: n.episode, episodeName: nil)
        player.close()
        app.playback = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { app.playback = next }
    }

    // MARK: panels

    func openPanel(_ p: PlayerPanel) {
        hideTask?.cancel()
        Haptics.press()
        if p == .subtitles { subFolder = nil }
        // QBB2-19: a list pours out of its chip on a spring that settles a little past its size (the web kit's
        // menu "neck"); the side panel keeps its firm slide.
        let isList: Bool = p == .audio || p == .subtitles || p == .settings
        // QBB2-57: a list springs out of its own chip (scale + fade from the chip's point).
        let anim: Animation = Motion.reduceMotion ? Motion.fade : (isList ? Self.listSpringOpen : .spring(response: 0.24, dampingFraction: 1))
        withAnimation(anim) { panel = p }
    }

    func closePanel() {
        let anim: Animation = Motion.reduceMotion ? Motion.fade : (listOpen ? Self.listSpringClose : .timingCurve(0.55, 0, 0.3, 1, duration: 0.38))
        withAnimation(anim) { panel = nil }
        scheduleHide()
    }

    /// QBB2-57: the lists' spring - out with a small settle, back in without one.
    static let listSpringOpen: Animation = .spring(response: 0.34, dampingFraction: 0.8)
    static let listSpringClose: Animation = .spring(response: 0.24, dampingFraction: 1)

    // MARK: controls visibility

    func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            // QBB2-55: never while a reload runs (its ring is in the play button); hidden once it is done.
            guard !Task.isCancelled, player.isPlaying, panel == nil, scrub == nil, !player.refreshing else { return }
            controls = false
        }
    }

    func toggleControls() {
        controls.toggle()
        if controls { scheduleHide() }
    }

    /// QBB2-22 (PlayerGestureLayer): taps and pinch as before, plus scrub / brightness / volume / shrink drags.
    var gestureLayer: some View {
        PlayerGestureLayer(player: player,
                           onTap: { tapped($0) },
                           onBegin: { hideTask?.cancel() },
                           onEnd: { scheduleHide() },
                           onPull: { p in
                               if p == 0 {
                                   withAnimation(Motion.reduceMotion ? Motion.fade : .spring(response: 0.3, dampingFraction: 0.85)) { pull = 0 }
                               } else {
                                   pull = p
                               }
                           },
                           onMinimize: { minimize() })
    }

    /// One tap shows / hides the controls; a second quick tap on the same side seeks 10 s (true = it did).
    func tapped(_ dir: Int) -> Bool {
        let now = Date()
        if let l = lastTap, l.side == dir, now.timeIntervalSince(l.at) < 0.3 {
            lastTap = (dir, now)
            Haptics.press()
            player.skip(Double(dir) * 10)
            if dir < 0 { backBounce += 1 } else { fwdBounce += 1 }
            if !controls { withAnimation(Motion.fade) { controls = true } }
            scheduleHide()
            return true
        }
        lastTap = (dir, now)
        toggleControls()
        return false
    }

    /// QBB2-22: into the mini player: the controller is handed over still playing, the full player closes at once
    /// (no slide), the app turns back to portrait.
    func minimize() {
        guard !leaving, player.phase == .playing else {
            pull = 0
            return
        }
        leaving = true
        Haptics.confirm()
        SystemLevels.restoreBrightness()
        panel = nil
        hideTask?.cancel()
        PlayerSession.shared.minimize(player)
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { app.playback = nil }
        Orientation.set(.portrait)
    }

    /// QBB2-16: عربي, English and تركي at the top, every other language inside "لغات أخرى".
    var menu: (pinned: [SubtitleFolder], others: [SubtitleFolder]) { SubtitleMenu.top(folders) }
}

enum PlayerPanel: Equatable { case audio, subtitles, sources, download, settings }

/// macOS-style fold: the list shrinks into the point it came from (its button), narrowing slower than it
/// shortens, and fades only at the very end. No blur. Reduce Motion: a plain fade.
struct GenieFold: ViewModifier, Animatable {
    var progress: Double
    let anchor: UnitPoint
    let reduce: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = max(0, min(1, progress))
        let sx = 0.08 + 0.92 * pow(p, 0.6)
        let sy = 0.05 + 0.95 * pow(p, 1.5)
        content
            .scaleEffect(x: reduce ? 1 : sx, y: reduce ? 1 : sy, anchor: anchor)
            .opacity(reduce ? p : min(1, p / 0.3))
    }
}

/// HDR / Dolby Vision words in a source's name (item 38b): shown as a small outlined badge. QBB2-30: it is only
/// what the name claims (read in QBKit's NameFormat); what really plays is shown in the player's top bar.
enum HDRTag {
    static func of(_ s: AddonStream) -> String? { NameFormat.range(s.label).shortTag }
}

/// Lowercased words of a label (letters and digits).
enum LanguageTagsWords {
    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
}

/// The website's player greys: round controls and pills rgb(38 38 40 / 0.72) over a blur, lists rgb(30 30 32 / 0.9)
/// over a stronger blur (styles.css .pl-round, .pl-pill, .pl-pop). Dark only, so the picture never shows through
/// lighter.
enum PlayerChrome {
    static func glass<S: Shape>(_ shape: S) -> some View {
        ZStack {
            // Glass turned off ("تقليل الزجاج"): a solid dark surface instead of the frosted material.
            if Theme.glassOn {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(Theme.glassSolidStrong)
            }
            shape.fill(Theme.Site.playerControl)
        }
        .environment(\.colorScheme, .dark)
        // QBB2-19: frosted glass with a one-pixel light rim.
        .overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: Theme.hair))
    }

    /// Mix `--glass-strong` (rgb 20 20 22 / 0.78 over a blur, white 9 % rim, white 16 % top highlight): the player's
    /// control slab. A material, not system glass, so the glass chips inside it never sit glass on glass.
    static func slab<S: Shape>(_ shape: S) -> some View {
        ZStack {
            // Redesign: behind the reduce-glass switch too (a solid dark slab when glass is off).
            if Theme.glassOn {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(Theme.glassSolidStrong)
            }
            shape.fill(Theme.Site.glassStrong)
        }
        .environment(\.colorScheme, .dark)
        .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.09)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: Theme.hair))
    }

    static func list<S: Shape>(_ shape: S) -> some View {
        ZStack {
            if Theme.glassOn {
                shape.fill(.thinMaterial)
            } else {
                shape.fill(Theme.glassSolidStrong)
            }
            shape.fill(Theme.Site.playerList)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Round control: solid dark grey, white symbol at full opacity, fine border. No scale (stays pixel sharp).
struct PlayerRoundButton: View {
    let icon: String
    var size: CGFloat = 52
    let label: String
    /// Changes when a double tap jumped: the icon gives one small bounce (Reduce Motion: a soft pulse).
    var bounce = 0
    /// The site's ring turning inside the button (buffering).
    var busy = false
    /// Mix: a plain icon (inside the control slab) instead of a glass circle; the tap area is the same.
    var plain = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            ZStack {
                // The icon swaps at once (no cross-fade, no symbol morph: item 16), whatever animation is running.
                Image(systemName: icon)
                    .font(.system(size: (size * (plain ? 0.5 : 0.4)).rounded(), weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.identity)
                    .id(icon)
                    .transition(.identity)
                    .modifier(BounceOnChange(trigger: bounce))
                    .opacity(busy ? 0 : 1)
                    .transaction { $0.animation = nil }
                if busy {
                    RingSpinner(size: (size * 0.36).rounded(), tint: Theme.accent)
                }
            }
                .frame(width: size, height: size)
                // QBB2-19: interactive Liquid Glass on iOS 26 (it swells under the finger by itself), frosted before.
                .modifier(PlayerRoundSurface(plain: plain))
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
    }
}

/// The round control's surface: interactive glass, or nothing for a plain icon inside the Mix control slab.
struct PlayerRoundSurface: ViewModifier {
    let plain: Bool
    func body(content: Content) -> some View {
        if plain {
            content
        } else {
            // Redesign: the player's one glass (GlassStyle.player; solid when glass is off).
            content.playerGlass(Circle(), interactive: true)
        }
    }
}

struct BounceOnChange: ViewModifier {
    let trigger: Int
    func body(content: Content) -> some View {
        if Motion.reduceMotion {
            content.symbolEffect(.pulse, options: .nonRepeating, value: trigger)
        } else {
            content.symbolEffect(.bounce, options: .nonRepeating, value: trigger)
        }
    }
}

/// QBB2-14: the time bar alone watches the film's clock (the rest of the screen is not rebuilt on every tick).
struct ClockScrubber: View {
    @ObservedObject var clock: PlayerClock
    let duration: Double
    @Binding var scrub: Double?
    let commit: (Double) -> Void

    var body: some View {
        Scrubber(time: clock.time, duration: duration, scrub: $scrub, commit: commit)
    }
}

/// Thin scrub bar: white played part, grows on touch, time bubble while dragging, one seek on release.
struct Scrubber: View {
    let time: Double
    let duration: Double
    @Binding var scrub: Double?
    let commit: (Double) -> Void
    /// QBB2-15: the current drag (grab relative to the knob) and whether it was cancelled by sliding off the bar.
    @State private var drag: ScrubDrag?
    @State private var dragCancelled = false

    var body: some View {
        let shown = scrub ?? time
        let frac = duration > 0 ? min(1, max(0, shown / duration)) : 0
        let active = scrub != nil
        // Mix: elapsed · bar · remaining on one line inside the slab; the played part is the red accent, the knob
        // white.
        HStack(spacing: 12) {
            Text(PlaybackServices.clock(shown))
                .font(Typo.mono(12))
                .foregroundStyle(Theme.text2)
                .fixedSize()
            GeometryReader { g in
                let w = g.size.width
                let h: CGFloat = active ? 8 : 4
                let knob: CGFloat = active ? 18 : 12
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25)).frame(height: h)
                    Capsule().fill(Theme.accent).frame(width: max(h, w * frac), height: h)
                    Circle().fill(Color.white).frame(width: knob, height: knob)
                        .offset(x: min(max(0, w * frac - knob / 2), w - knob))
                }
                // Between the player's quarter-second readings the bar glides (never while his finger drags it).
                .animation(active ? nil : .linear(duration: 0.25), value: frac)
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
                            guard duration > 0, w > 0, !dragCancelled else { return }
                            // QBB2-15: finger far above or below the bar → the drag is dropped, nothing is seeked.
                            if ScrubDrag.isCancelled(verticalTravel: Double(v.translation.height)) {
                                if scrub != nil { Haptics.tick() }
                                dragCancelled = true
                                drag = nil
                                scrub = nil
                                return
                            }
                            let d = drag ?? ScrubDrag(startX: Double(v.startLocation.x), fraction: Double(frac), width: Double(w))
                            if drag == nil { drag = d; Haptics.tick() }
                            scrub = d.fraction(atX: Double(v.location.x)) * duration
                        }
                        .onEnded { _ in
                            if !dragCancelled, let s = scrub { commit(s) }
                            scrub = nil
                            drag = nil
                            dragCancelled = false
                        }
                )
                .animation(Motion.snappy, value: active)
            }
            .frame(height: 32)
            Text("-" + PlaybackServices.clock(max(0, duration - shown)))
                .font(Typo.mono(12))
                .foregroundStyle(Theme.text2)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("شريط التقدم"))
        .accessibilityValue(PlaybackServices.clock(shown))
        .accessibilityIdentifier("player.scrubber")
    }
}

/// The add-on subtitle line, drawn by the app: white text only (black and white rule) with his size and style,
/// centred near the bottom, lifted above the scrubber while the controls show. Arabic lines read right to left.
/// Audit fix 2: the subtitle line, observed on its own (PlayerLive) so a new line redraws only this overlay.
struct LiveSubtitleOverlay: View {
    @ObservedObject var live: PlayerLive
    let settings: SubtitleSettings
    let raised: Bool

    var body: some View {
        SubtitleOverlay(text: live.subtitleLine, settings: settings, raised: raised)
    }
}

/// Audit fix 2: the stall ring over the film, observed on its own (PlayerLive).
/// QBB2-55: not while a reload runs - its one ring is in the play button (the controls stay up).
struct PlayerBufferRing: View {
    @ObservedObject var live: PlayerLive
    let hidden: Bool

    var body: some View {
        if live.buffering && !hidden {
            RingSpinner(size: 34)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityIdentifier("player.bufferRing")
        }
    }
}

/// Audit fix 2: the big play / pause button, observed on its own for the stall flag (PlayerLive).
/// QBB2-16: the play button rings while the film is stalled, and right after play / watch again until the film
/// really moves (the first second after a resume used to show nothing).
/// QBB2-55: a reload (the button beside the network pill) shows its only ring here too, in place of the icon.
struct PlayPauseLiveButton: View {
    @ObservedObject var live: PlayerLive
    let isPlaying: Bool
    let refreshing: Bool
    let startPending: Bool
    /// A ±10 s seek that has not landed yet: shown here, never on the skip buttons (their places stay fixed).
    var seeking = false
    var size: CGFloat = 62
    var plain = false
    let action: () -> Void

    private var busy: Bool { refreshing || seeking || ((live.buffering || startPending) && isPlaying) }

    var body: some View {
        PlayerRoundButton(icon: isPlaying ? "pause.fill" : "play.fill", size: size,
                          label: isPlaying ? L("إيقاف مؤقت") : L("تشغيل"),
                          busy: busy, plain: plain, action: action)
            .accessibilityIdentifier("player.playPause")
            .accessibilityValue(busy ? "busy" : "idle")
    }
}

struct SubtitleOverlay: View {
    let text: String?
    let settings: SubtitleSettings
    let raised: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let text, !text.isEmpty {
                line(text)
                    .padding(.horizontal, 48)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(text)
                    .accessibilityIdentifier("player.subtitleText")
                    .accessibilityValue("\(settings.size.rawValue) \(settings.color.rawValue) \(settings.style.rawValue)")
            }
        }
        // QBB2-18: his lift moves the line up to about a third of the screen (TryBox's position slider).
        // Mix: clear of the control slab (~120 pt with its margin) while the controls show.
        .padding(.bottom, (raised ? 124 : 26) + CGFloat(settings.lift) * 110)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .horizontal)
        .animation(Motion.reduceMotion ? nil : Motion.smoothOut(0.3), value: raised)
    }

    private static func rtl(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
    }

    @ViewBuilder
    private func line(_ text: String) -> some View {
        // QBB2-22: his size choice times his own text scale (A− / A+ in the subtitle list).
        let size = CGFloat(settings.points)
        let c = settings.color.rgb
        let label = Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b))
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, Self.rtl(text) ? .rightToLeft : .leftToRight)
        switch settings.style {
        case .outline:
            // A crisp black edge: the same text drawn under itself in four directions.
            label
                .shadow(color: .black, radius: 0, x: 1, y: 1)
                .shadow(color: .black, radius: 0, x: -1, y: -1)
                .shadow(color: .black, radius: 0, x: 1, y: -1)
                .shadow(color: .black, radius: 0, x: -1, y: 1)
        case .box:
            // QBB2-22: a soft dark pill behind the words (rounder, a little more room).
            label
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Color.black.opacity(settings.boxOpacity), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .shadow:
            label
                .shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
        }
    }
}

/// QBB2-57: a list's scrolling part: its fixed height (computed, never measured), a soft bounce, a scroll bar that
/// shows itself once on opening, and a soft fade at its bottom edge when there is more to scroll.
struct ListScroll: ViewModifier {
    let height: CGFloat
    let scrolls: Bool

    func body(content: Content) -> some View {
        content
            .scrollIndicators(scrolls ? .automatic : .never)
            .scrollIndicatorsFlash(onAppear: scrolls)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: height)
            .mask {
                if scrolls {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.9),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    Rectangle()
                }
            }
    }
}
