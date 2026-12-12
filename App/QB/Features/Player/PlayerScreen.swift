import SwiftUI
import UIKit
import QBKit
import Network

/// The player: the preparing screen first, then the film in landscape with clean controls. Top: close and the title,
/// and the network pill (speed and seconds loaded; a tap reloads the same link at the same second). Bottom: the
/// subtitle, sound and sources buttons beside the time bar (item 2).
struct PlayerScreen: View {
    let request: PlaybackRequest
    @EnvironmentObject private var app: AppState
    @StateObject private var player: PlayerController
    @ObservedObject private var subtitlePrefs = SubtitlePrefs.shared
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var direction
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var panel: PlayerPanel?
    @State private var scrub: Double?
    @State private var backBounce = 0
    @State private var fwdBounce = 0
    @State private var lastTap: (side: Int, at: Date)?
    @State private var leaving = false
    @State private var audioButton: CGRect = .zero
    @State private var subtitleButton: CGRect = .zero
    @State private var settingsButton: CGRect = .zero
    /// QBB2-18 (TryBox): the screen lock - every control and gesture is off until he taps the lock again.
    @State private var locked = false
    /// While locked, a tap shows the unlock button for a moment.
    @State private var lockHint = false
    @State private var lockHintTask: Task<Void, Never>?
    /// The subtitle language folder open in the list (nil = the folders).
    @State private var subFolder: String?
    /// QBB2-19 (Liquid Glass UI Menu): the chips' glass and their lists' glass share ids here, so on iOS 26 a chip's
    /// glass pours into its list and back.
    @Namespace private var glassNS
    /// QBB2-19: the option pairs in the lists (fit/fill, size, style, auto sync) travel as a lens.
    /// QBB2-55: Wi-Fi or mobile data for the network pill (watched only while the player is on screen).
    @StateObject private var link = PlayerLinkWatch()
    @Namespace private var choiceNS
    /// QBB2-22: how far the shrink-down pull has gone (0 ... 1); the picture follows the finger.
    @State private var pull: Double = 0
    /// QBB2-31: the content-advisory card on screen (nil = hidden) and its show / hide timer.
    @State private var advisory: ContentAdvisory?
    @State private var advisoryTask: Task<Void, Never>?

    init(request: PlaybackRequest) {
        self.request = request
        // QBB2-22: back from the mini player (or the same film opened again while it plays there): the running
        // controller is taken back - nothing is reopened.
        _player = StateObject(wrappedValue: PlayerSession.shared.take(request) ?? PlayerController(request: request))
    }

    private var preparing: Bool { player.phase != .playing && player.phase != .stopped }
    private var listOpen: Bool { panel == .audio || panel == .subtitles || panel == .settings }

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
                        if panel == .audio {
                            trackList(kind: .audio, anchor: audioButton, screen: g.size)
                        }
                        if panel == .subtitles {
                            trackList(kind: .subtitles, anchor: subtitleButton, screen: g.size)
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
    private func presentAdvisory() {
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

    private func dismissAdvisory() {
        advisoryTask?.cancel()
        withAnimation(Motion.fade) { advisory = nil }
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

    /// A row picked in the sources panel. Playing: the panel slides away by itself, then the source loads (on the
    /// preparing screen, or behind the switching screen mid-film). Download: the download starts and the panel closes.
    private func picked(_ row: SourceRow) {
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
    private func playNext() {
        guard let n = player.nextEpisode else { return }
        let next = DownloadManager.shared.playbackRequest(item: request.item, details: request.details, season: n.season,
                                                          episode: n.episode, episodeName: nil)
        player.close()
        app.playback = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { app.playback = next }
    }

    // MARK: panels

    private func openPanel(_ p: PlayerPanel) {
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

    private func closePanel() {
        let anim: Animation = Motion.reduceMotion ? Motion.fade : (listOpen ? Self.listSpringClose : .timingCurve(0.55, 0, 0.3, 1, duration: 0.38))
        withAnimation(anim) { panel = nil }
        scheduleHide()
    }

    /// QBB2-57: the lists' spring - out with a small settle, back in without one.
    private static let listSpringOpen: Animation = .spring(response: 0.34, dampingFraction: 0.8)
    private static let listSpringClose: Animation = .spring(response: 0.24, dampingFraction: 1)

    // MARK: controls visibility

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            // QBB2-55: never while a reload runs (its ring is in the play button); hidden once it is done.
            guard !Task.isCancelled, player.isPlaying, panel == nil, scrub == nil, !player.refreshing else { return }
            controls = false
        }
    }

    private func toggleControls() {
        controls.toggle()
        if controls { scheduleHide() }
    }

    /// QBB2-22 (PlayerGestureLayer): taps and pinch as before, plus scrub / brightness / volume / shrink drags.
    private var gestureLayer: some View {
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
    private func tapped(_ dir: Int) -> Bool {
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
    private func minimize() {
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

    // MARK: controls

    private var controlsLayer: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 110)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).frame(height: 150)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // QBB2-18 (TryBox): the top bar, the time bar, then the chips centred under it.
            VStack(spacing: 10) {
                topBar
                Spacer()
                ClockScrubber(clock: player.clock, duration: player.duration, scrub: $scrub) { t in
                    player.seek(to: t)
                    scheduleHide()
                }
                .environment(\.layoutDirection, .leftToRight)
                bottomButtons
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 6)

            if player.ended {
                endCard
            } else {
                transport
                    .opacity(listOpen ? 0 : 1)
                    .allowsHitTesting(!listOpen)
            }
        }
    }

    /// QBB2-18 (TryBox): the leading corner (right in Arabic) holds the back chevron and the title; the other corner
    /// one glass group - lock, fill/fit, AirPlay (AVPlayer only) - with ONE network chip beside it (TryBox shows its
    /// connection state up to three times; here it is only ever this chip). The title truncates; nothing overlaps.
    private var topBar: some View {
        HStack(spacing: 10) {
            PlayerRoundButton(icon: "chevron.backward", size: 36, label: L("رجوع")) { close() }
                .accessibilityIdentifier("player.close")
            VStack(alignment: .leading, spacing: 2) {
                Text(request.item.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let line = PreparingView.episodeLine(request) {
                    Text(line)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
            }
            .layoutPriority(-1)
            Spacer(minLength: 12)
            NowPlayingFormatBadge(badges: player.nowPlaying)   // QBB2-30: only what really plays
            // QBB2-30: spatial audio is real only for multichannel sound through AVPlayer.
            SpatialAudioBadge(allowed: player.nowPlaying.multichannel)   // QBB2-27 (item 95)
            if !ProfileManager.shared.isKids {
                MomentBookmarkButton(request: request, player: player)   // QBB2-27 (item 99)
            }
            NetworkPill(speed: player.netSpeed, ahead: player.netAhead, warn: player.stallSoon, link: link.kind,
                        player: player) { open in
                if open { hideTask?.cancel() } else { scheduleHide() }
            }
            .fixedSize()
            ReloadSourceButton(busy: player.refreshing) {
                player.refresh()
                scheduleHide()
            }
            toolGroup
                .fixedSize()
        }
        .frame(height: 44)
        .opacity(listOpen ? 0 : 1)
        .allowsHitTesting(!listOpen)
        .accessibilityHidden(listOpen)
    }

    /// Lock, fill/fit and AirPlay in one glass capsule (TryBox's group), each a 44 pt tap target.
    private var toolGroup: some View {
        HStack(spacing: 0) {
            // QBB2-22: shrink into the mini player (the same as swiping down on the middle of the film).
            toolIcon("chevron.down", label: L("تصغير المشغل"), id: "player.minimize") { minimize() }
                .opacity(player.phase == .playing ? 1 : 0.4)
            toolIcon("lock.open", label: L("قفل الشاشة"), id: "player.lock") {
                withAnimation(Motion.fade) {
                    locked = true
                    controls = false
                    panel = nil
                }
                showLockHint()
            }
            // QBB2-13: fill the screen (edges cut, no black bars) or fit the whole picture. Dim until the film's
            // first frame shows (the controller moves to .playing on it; .switching keeps the old one).
            toolIcon(prefs.fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                     label: prefs.fillScreen ? L("ملاءمة الشاشة") : L("ملء الشاشة"), id: "player.fill") {
                player.setFill(!prefs.fillScreen)
                scheduleHide()
            }
            .accessibilityValue(prefs.fillScreen ? "fill" : "fit")
            .opacity(player.phase == .playing || player.phase == .switching ? 1 : 0.4)
            // QBB2-22: system Picture in Picture - AVPlayer only (VLC has no AVPlayerLayer to hand to the system).
            if player.pipAvailable {
                toolIcon(player.pipActive ? "pip.exit" : "pip.enter", label: L("صورة داخل صورة"), id: "player.pip") {
                    player.togglePiP()
                }
                .accessibilityValue(player.pipActive ? "on" : "off")
            }
            // QBB2-67: the film in an outside player (only when one is installed and the film is a web link, never
            // a downloaded file). Plain items inside this glass capsule (no glass on glass).
            externalPlayerItem
            if player.engineName == "AVPlayer" {
                AirPlayButton()
                    .frame(width: 40, height: 36)
                    .accessibilityLabel("AirPlay")
                    .accessibilityIdentifier("player.airplay")
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 36)
        // QBB2-19 (Liquid Glass UI Button Group): one body of interactive glass for the three - the items are plain,
        // and a press on any of them swells the whole body (iOS 26); the frosted capsule before.
        .glassSurface(Capsule(), style: .player, interactive: true) { PlayerChrome.glass(Capsule()) }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// QBB2-67: one installed outside player: a tap opens the film there; several: a menu «فتح في …».
    @ViewBuilder
    private var externalPlayerItem: some View {
        let outside = player.externalLink == nil ? [] : ExternalPlayer.allCases.filter(\.installed)
        if outside.count == 1, let only = outside.first {
            toolIcon("arrow.up.forward.app", label: L("فتح في مشغّل آخر"), id: "player.external") {
                player.openExternally(only)
            }
            .accessibilityHint(L("فتح في %@", only.name))
        } else if outside.count > 1 {
            Menu {
                ForEach(outside) { p in
                    Button(L("فتح في %@", p.name)) {
                        Haptics.press()
                        player.openExternally(p)
                    }
                    .accessibilityIdentifier("player.external.\(p.rawValue)")
                }
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityLabel(L("فتح في مشغّل آخر"))
            .accessibilityIdentifier("player.external")
        }
    }

    private func toolIcon(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.identity)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// QBB2-18: locked - the picture only. A tap anywhere shows the unlock button (same corner as the lock) for 3 s.
    private var lockedLayer: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { showLockHint() }
                .accessibilityHidden(true)
            if lockHint {
                Button {
                    Haptics.press()
                    lockHintTask?.cancel()
                    withAnimation(Motion.fade) {
                        locked = false
                        lockHint = false
                        controls = true
                    }
                    scheduleHide()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 14, weight: .semibold))
                        Text(L("فتح القفل")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .glassSurface(Capsule(), style: .player, interactive: true) { PlayerChrome.glass(Capsule()) }
                    .contentShape(Capsule())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .transition(.opacity)
                .accessibilityIdentifier("player.unlock")
            }
        }
        .screenID("player.locked")
    }

    private func showLockHint() {
        lockHintTask?.cancel()
        withAnimation(Motion.fade) { lockHint = true }
        lockHintTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { lockHint = false }
        }
    }

    /// QBB2-18 (TryBox): the chips centred under the time bar - the quality (opens the sources), الترجمة, الصوت and
    /// الإعدادات. Always in the same place; the lists grow out of their chip.
    private var bottomButtons: some View {
        HStack(spacing: 8) {
            chromeButton(icon: "rectangle.stack.fill", title: qualityTitle, id: "player.sources", open: panel == .sources) {
                openPanel(.sources)
            }
            chromeButton(icon: "captions.bubble.fill", title: L("الترجمة"), id: "player.subtitles", open: panel == .subtitles) {
                openPanel(.subtitles)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { subtitleButton = $0 }
            .opacity(player.subtitles.count > 1 ? 1 : 0.4)
            .allowsHitTesting(player.subtitles.count > 1)
            chromeButton(icon: "speaker.wave.2.fill", title: L("الصوت"), id: "player.audio", open: panel == .audio) {
                openPanel(.audio)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { audioButton = $0 }
            chromeButton(icon: "gearshape.fill", title: L("الإعدادات"), id: "player.settings", open: panel == .settings) {
                openPanel(.settings)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsButton = $0 }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity)
        .opacity(listOpen ? 0 : 1)
    }

    /// "4K", "1080p", "720p" for the film playing, else المصادر.
    private var qualityTitle: String {
        guard let q = player.quality else { return L("المصادر") }
        return q >= 2000 ? "4K" : "\(q)p"
    }

    private func chromeButton(icon: String, title: String, id: String, open: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            // QBB2-19 (Liquid Glass UI Menu): iOS 26 glass carrying its list's id while the list is closed; opening
            // hands the glass to the list (it pours out of the chip), closing hands it back. Frosted chip before.
            .glassSurface(Capsule(), style: .player, id: open ? nil : id, in: glassNS, interactive: true) { PlayerChrome.glass(Capsule()) }
            .contentShape(Capsule())
            .opacity(open ? 0 : 1)
        }
        .buttonStyle(JellyPressStyle(haptic: true, glass: true))
        .accessibilityIdentifier(id)
    }

    private var transport: some View {
        HStack(spacing: 48) {
            // QBB2-16: the button itself bounces on a tap (before, only the double tap did), and rings when its seek
            // has not landed after a moment.
            PlayerRoundButton(icon: "gobackward.10", size: 46, label: L("رجوع 10 ثواني"), bounce: backBounce,
                              busy: player.seekBusy == -1 && !player.refreshing) {
                backBounce += 1
                player.skip(-10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.back10")
            PlayPauseLiveButton(live: player.live, isPlaying: player.isPlaying, refreshing: player.refreshing,
                                startPending: player.startPending) {
                player.togglePlay()
                scheduleHide()
            }
            PlayerRoundButton(icon: "goforward.10", size: 46, label: L("تقديم 10 ثواني"), bounce: fwdBounce,
                              busy: player.seekBusy == 1 && !player.refreshing) {
                fwdBounce += 1
                player.skip(10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.fwd10")
        }
        .environment(\.layoutDirection, .leftToRight)
    }


    /// The end of the film: watch again from the start, or the next episode (item 24).
    private var endCard: some View {
        HStack(spacing: 12) {
            // QBB2-20: the label wears the glass itself (drawn on top on iOS 26). As a SecondaryButton its glass was a
            // background composited over the words: an empty grey box beside "الحلقة التالية".
            Button {
                player.replay()
                scheduleHide()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 15, weight: .bold))
                    Text(L("إعادة المشاهدة")).font(Typo.button()).lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .glassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), style: .player, interactive: true) {
                    PlayerChrome.glass(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .frame(width: 190)
            .accessibilityIdentifier("player.replay")
            // QBB2-22: never after a give-up on a dead link (AwayRecovery): only at the episode's real end.
            if player.nextEpisode != nil, player.realEnd {
                PrimaryButton(title: L("الحلقة التالية"), icon: "forward.end.fill", height: 46) { playNext() }
                    .frame(width: 190)
                    .accessibilityIdentifier("player.nextEpisode")
            }
        }
        .screenID("player.endCard")
    }

    // MARK: sound and subtitle lists: grown out of their button (now at the bottom: they open upward)

    private enum ListKind { case audio, subtitles, settings }

    /// QBB2-20: compact (was 260): narrower lists, smaller rows and text. QBB2-57: 212.
    private static let listWidth: CGFloat = 212

    /// The glassEffectID a list shares with the chip that opens it.
    private static func chipID(_ kind: ListKind) -> String {
        switch kind {
        case .audio: return "player.audio"
        case .subtitles: return "player.subtitles"
        case .settings: return "player.settings"
        }
    }

    private func trackList(kind: ListKind, anchor: CGRect, screen: CGSize) -> some View {
        let rowH: CGFloat = Self.rowHeight
        let rows: Int
        if kind == .settings {
            rows = 0
        } else if kind == .audio {
            rows = max(1, player.audioTracks.count)
        } else if subFolder == Self.othersID {
            rows = menu.others.count + 1
        } else if let f = subFolder {
            rows = (folders.first { $0.code == f }?.items.count ?? 0) + 1
        } else {
            rows = menu.pinned.count + (menu.others.isEmpty ? 0 : 1) + 1 + (noArabic ? 1 : 0) + quickChoices.count
                + (damagedNote == nil ? 0 : 1)
        }
        // QBB2-57: the list stands ABOVE its own chip and grows from it toward the screen's edge on that side
        // (never toward the middle of the film): a chip left of centre puts the list's right edge on the chip's
        // right edge, one right of centre its left edge on the chip's left edge. The chip's frame is only read
        // here (it never depends on the list), so nothing measured goes back into the chips' layout.
        let towardLeft = anchor.midX < screen.width / 2
        let x0 = towardLeft ? anchor.maxX - Self.listWidth : anchor.minX
        let left = min(max(16, x0), max(16, screen.width - Self.listWidth - 16))
        let extra = kind == .subtitles && subFolder == nil ? Self.subtitleControlsHeight : (kind == .settings ? Self.settingsHeight : 0)
        let content = CGFloat(rows) * (rowH + 4) + extra
        // QBB2-20: the list always fits ABOVE the bottom bar (its bottom 8 pt over the chip that opened it, never
        // over the chips, the time bar's labels or off the screen) and scrolls inside when it is longer.
        // QBB2-57: and never taller than two thirds of the screen, so the middle of the film stays clear.
        let chrome: CGFloat = Self.listPad * 2 + 2 + Self.listHeader + 8
        let fromBottom = anchor.midY > screen.height / 2
        let room: CGFloat = fromBottom ? anchor.minY - 8 - 8 : screen.height - anchor.maxY - 8 - 8
        let cap = min(room, (screen.height * 0.66).rounded())
        let maxH = max(80, cap - chrome)
        let listH = min(content, maxH)
        let single = kind == .audio && player.audioTracks.count <= 1
        let panelH: CGFloat = single ? chrome + 18 : chrome + listH
        // Below the middle: the list opens upward, its bottom just above the button.
        let top = fromBottom ? max(8, anchor.minY - 8 - panelH) : min(screen.height - 8 - panelH, anchor.maxY + 8)
        let unit = UnitPoint(x: (anchor.midX - left) / Self.listWidth, y: (anchor.midY - top) / max(1, panelH))
        return list(kind: kind, listHeight: listH, scrolls: content > listH + 1)
            .environment(\.layoutDirection, direction)
            .frame(width: Self.listWidth, height: panelH, alignment: .top)
            // QBB2-19: dark Liquid Glass with its chip's id (iOS 26). QBB2-57: the only glass in the list - its rows,
            // buttons and checks inside are plain.
            .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), style: .playerList,
                          id: Self.chipID(kind), in: glassNS) {
                PlayerChrome.list(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .modifier(FlatBeforeGlass())
            .position(x: left + Self.listWidth / 2, y: top + panelH / 2)
            // QBB2-57: a spring scale + fade out of the chip's own point (Reduce Motion: a fade).
            .transition(Motion.reduceMotion ? .opacity : .scale(scale: 0.5, anchor: unit).combined(with: .opacity))
            .zIndex(1)
    }

    /// QBB2-22: the quick choices that have a file now.
    private var quickChoices: [SubtitleQuick.Choice] {
        SubtitleQuick.Choice.allCases.filter { player.quickTrack($0) != nil }
    }

    private func quickTitle(_ c: SubtitleQuick.Choice) -> String {
        switch c {
        case .arabicOfficial: return LanguageFlag.emoji(for: "ar") + " " + L("عربي رسمي")
        case .arabicSynced: return LanguageFlag.emoji(for: "ar") + " " + L("عربي مُزامن تلقائيًا")
        case .english: return LanguageFlag.emoji(for: "en") + " English"
        }
    }

    private func quickCaption(_ c: SubtitleQuick.Choice) -> String? {
        if let t = player.quickTrack(c), player.subtitleLoading == t.id { return L("جارٍ التحميل…") }
        switch c {
        case .arabicOfficial:
            if case .some(.embedded) = player.quickTrack(c)?.source { return L("من ملف الفيلم") }
            return L("بدون مزامنة")
        case .arabicSynced:
            return player.currentQuick == .arabicSynced && player.syncState == .listening ? L("جارٍ مطابقة الترجمة مع الكلام...") : L("يطابق الكلام")
        case .english:
            return nil
        }
    }

    /// QBB2-22: "تم تخطي ٣ أسطر تالفة" when the subtitle on screen had broken lines that were left out (mended
    /// ones are not counted: he sees them). QBB2-28: digits through Format.digits (Western 0-9, as everywhere else in the app).
    private var damagedNote: String? {
        let n = player.subtitleReport?.damagedLines ?? 0
        guard n > 0 else { return nil }
        let count = Format.digits(String(n))
        switch n {
        case 1: return L("تم تخطي سطر تالف")
        case 2: return L("تم تخطي سطرين تالفين")
        case 3...10: return L("تم تخطي %@ أسطر تالفة", count)
        default: return L("تم تخطي %@ سطر تالف", count)
        }
    }

    /// QBB2-16: every subtitle source answered and there is no Arabic file.
    private var noArabic: Bool {
        player.subtitlesSearchDone && !player.subtitles.contains { $0.lang == "ar" }
    }

    private var folders: [SubtitleFolder] {
        SubtitleFolders.group(languages: Array(player.subtitles.dropFirst()).map(\.lang), preferred: subtitlePrefs.settings.language)
    }

    /// QBB2-16: عربي, English and تركي at the top, every other language inside "لغات أخرى".
    private var menu: (pinned: [SubtitleFolder], others: [SubtitleFolder]) { SubtitleMenu.top(folders) }
    private static let othersID = "__others"

    /// QBB2-20: compact list metrics. QBB2-57: rows 30 pt, 12 pt text, 8 pt padding, 24 pt header.
    private static let rowHeight: CGFloat = 30
    private static let listPad: CGFloat = 8
    private static let listHeader: CGFloat = 24

    @ViewBuilder
    private func list(kind: ListKind, listHeight: CGFloat, scrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if kind == .subtitles, subFolder != nil {
                    listIconButton(direction == .rightToLeft ? "chevron.right" : "chevron.left", label: L("رجوع")) {
                        // A language inside "لغات أخرى" goes back to that list; the rest to the top.
                        let inOthers = menu.others.contains { $0.code == subFolder }
                        withAnimation(Motion.smoothOut(0.25)) { subFolder = inOthers ? Self.othersID : nil }
                    }
                    .accessibilityIdentifier("subs.folderBack")
                }
                Text(kind == .settings ? L("الإعدادات") : kind == .audio ? L("الصوت") : (subFolder.map { $0 == Self.othersID ? L("لغات أخرى") : folderTitle($0) } ?? L("الترجمة")))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                listIconButton("xmark", label: L("إغلاق")) { closePanel() }
                    .accessibilityIdentifier(kind == .settings ? "player.settingsClose" : kind == .audio ? "player.audioClose" : "player.subtitlesClose")
            }
            .frame(height: Self.listHeader)
            if kind == .settings {
                ScrollView(.vertical) {
                    settingsControls
                        .padding(.bottom, scrolls ? 10 : 0)
                }
                .modifier(ListScroll(height: listHeight, scrolls: scrolls))
            } else if kind == .audio && player.audioTracks.count <= 1 {
                Text(L("هذا الملف فيه صوت واحد"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: 18)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        if kind == .audio {
                            ForEach(Array(player.audioTracks.enumerated()), id: \.element.id) { i, t in
                                trackRow(name: LanguageFlag.emoji(for: t.lang) + " " + t.name,
                                         caption: player.audioSwitching == t.id ? L("جارٍ التبديل…") : nil,
                                         on: t.id == player.currentAudio) {
                                    player.selectAudio(t.id)
                                }
                                .accessibilityIdentifier("audio.track.\(i)")
                            }
                        } else if subFolder == Self.othersID {
                            ForEach(Array(menu.others.enumerated()), id: \.element.id) { i, f in
                                folderRow(f)
                                    .accessibilityIdentifier("subs.otherFolder.\(i)")
                            }
                        } else if let f = subFolder, let folder = folders.first(where: { $0.code == f }) {
                            let files = Array(player.subtitles.dropFirst())
                            ForEach(Array(folder.items.enumerated()), id: \.element) { j, idx in
                                if files.indices.contains(idx) {
                                    let t = files[idx]
                                    trackRow(name: fileTitle(t, number: j + 1),
                                             caption: fileCaption(t),
                                             on: t.id == player.currentSubtitle) {
                                        player.selectSubtitle(t)
                                    }
                                    .accessibilityIdentifier("subs.file.\(j)")
                                }
                            }
                        } else {
                            // QBB2-22: the quick switch - one tap between the three he uses most.
                            ForEach(quickChoices, id: \.self) { c in
                                trackRow(name: quickTitle(c), caption: quickCaption(c), on: player.currentQuick == c) {
                                    player.selectQuick(c)
                                }
                                .accessibilityIdentifier("subs.quick.\(c.rawValue)")
                            }
                            if let off = player.subtitles.first {
                                trackRow(name: off.name, caption: nil, on: player.currentSubtitle == "off") { player.selectSubtitle(off) }
                                    .accessibilityIdentifier("subs.track.0")
                            }
                            if let note = damagedNote {
                                // QBB2-22: a quiet line, not a toast.
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(note)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(Theme.text3)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.rowHeight)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("subs.damagedNote")
                            }
                            if noArabic {
                                // QBB2-16: every source answered and none has an Arabic file: said plainly.
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(request.episode != nil ? L("ما لقيت ترجمة عربية لهذي الحلقة") : L("ما لقيت ترجمة عربية لهذا الفيلم"))
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.text2)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    if !SubtitleProviderStore.shared.subsourceConnected {
                                        Text(L("أضف مفتاح SubSource من إضافاتي"))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Theme.text3)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.rowHeight)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("subs.noArabic")
                            }
                            ForEach(Array(menu.pinned.enumerated()), id: \.element.id) { i, f in
                                folderRow(f)
                                    .accessibilityIdentifier("subs.folder.\(i)")
                            }
                            if !menu.others.isEmpty {
                                othersRow
                                    .accessibilityIdentifier("subs.folder.others")
                            }
                            subtitleControls
                        }
                    }
                    .padding(.bottom, scrolls ? 10 : 0)
                }
                .modifier(ListScroll(height: listHeight, scrolls: scrolls))
            }
        }
        .padding(Self.listPad)
        .padding(.top, 2)
        .screenID(kind == .settings ? "player.settingsSheet" : kind == .audio ? "player.audioSheet" : "player.subtitleSheet")
    }

    /// QBB2-57: a small plain icon button for a list's header (close, back): no glass of its own on the list's glass.
    private func listIconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.12), in: Circle())
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
    }

    private func folderName(_ code: String) -> String {
        if code == "und" { return L("لغة غير معروفة") }
        // QBB2-16: the three at the top, as he names them.
        switch code {
        case "ar": return L("عربي")
        case "en": return "English"
        case "tr": return L("تركي")
        default: return PlayerController.languageName(code) ?? code.uppercased()
        }
    }

    /// The folder's name with its flag (QBB2-16).
    private func folderTitle(_ code: String) -> String { LanguageFlag.emoji(for: code) + " " + folderName(code) }

    /// QBB2-16: "لغات أخرى": every other language, one folder each, a level down.
    private var othersRow: some View {
        let files = Array(player.subtitles.dropFirst())
        let playing = menu.others.contains { f in f.items.contains { files.indices.contains($0) && files[$0].id == player.currentSubtitle } }
        return Button {
            Haptics.tick()
            withAnimation(Motion.smoothOut(0.25)) { subFolder = Self.othersID }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("🌐 " + L("لغات أخرى")).font(.system(size: 12, weight: playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ لغة · %@ ملف", "\(menu.others.count)", "\(SubtitleMenu.othersCount(menu.others))"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Color.white.opacity(playing ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }

    /// QBB2-16: the row's small line: fetching, could not fetch, matched to the file, or where it came from.
    private func fileCaption(_ t: PlayerController.SubtitleTrack) -> String? {
        if player.subtitleLoading == t.id { return L("جارٍ التحميل…") }
        if player.subtitleFailed == t.id { return L("ما قدرت أحمّل الملف") }
        if player.matchedSubtitles.contains(t.id) { return L("مطابقة للملف") }
        return t.from
    }

    private func fileTitle(_ t: PlayerController.SubtitleTrack, number: Int) -> String {
        if case .embedded = t.source { return t.name }
        return "\(folderName(t.lang ?? "und")) \(number)"
    }

    /// One language: its name, how many files, the one playing marked, a chevron.
    private func folderRow(_ f: SubtitleFolder) -> some View {
        let files = Array(player.subtitles.dropFirst())
        let playing = f.items.contains { files.indices.contains($0) && files[$0].id == player.currentSubtitle }
        return Button {
            Haptics.tick()
            withAnimation(Motion.smoothOut(0.25)) { subFolder = f.code }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(folderTitle(f.code)).font(.system(size: 12, weight: playing ? .bold : .semibold)).lineLimit(1)
                    Text(L("%@ ملف", "\(f.items.count)"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 4)
                if playing { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                Image(systemName: direction == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Color.white.opacity(playing ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }

    // MARK: settings (QBB2-18, TryBox's الإعدادات): picture size, playback, the subtitle look

    /// QBB2-57: the settings' height (an estimate from the fixed rows below; only sizes the list, never measured).
    private static let settingsHeight: CGFloat = 382  // 3×20 + 2×10 + 30 + 30 + (44 + 28 + 4×30 + 5×8) + 10 (one literal: QBB2-71, type-check time)

    private static let subtitleColors: [SubtitleSettings.TextColor] = [.white, .yellow, .cyan, .green]

    private var settingsControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlGroup(L("أبعاد الفيديو")) {
                HStack(spacing: 4) {
                    choice(title: L("ملاءمة"), on: !prefs.fillScreen, id: "settings.fit", group: "fill") { player.setFill(false) }
                    choice(title: L("ملء الشاشة"), on: prefs.fillScreen, id: "settings.fill", group: "fill") { player.setFill(true) }
                }
            }
            controlGroup(L("التشغيل")) {
                Toggle(isOn: $prefs.autoSkipIntro) {
                    Text(L("تخطي المقدمة تلقائيًا"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .tint(Theme.red)
                .controlSize(.mini)
                .padding(.horizontal, 10)
                .frame(height: Self.rowHeight)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("settings.autoSkipIntro")
            }
            controlGroup(L("مظهر الترجمة")) {
                VStack(alignment: .leading, spacing: 8) {
                    subtitlePreview
                    HStack(spacing: 10) {
                        ForEach(Array(Self.subtitleColors.enumerated()), id: \.element) { i, c in
                            colorDot(c, index: i)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 28)
                    HStack(spacing: 4) {
                        ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                            choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "settings.subSize.\(size.rawValue)", group: "settings.size") {
                                subtitlePrefs.settings.size = size
                            }
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                            choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "settings.subStyle.\(style.rawValue)", group: "settings.style") {
                                subtitlePrefs.settings.style = style
                            }
                        }
                    }
                    slider(L("الموضع"), value: Binding(get: { subtitlePrefs.settings.lift },
                                                        set: { subtitlePrefs.settings.lift = $0 }),
                           range: 0...1, id: "settings.subLift")
                    slider(L("الخلفية"), value: Binding(get: { subtitlePrefs.settings.boxOpacity },
                                                         set: { subtitlePrefs.settings.boxOpacity = $0 }),
                           range: 0.2...1, id: "settings.subBox")
                        .opacity(subtitlePrefs.settings.style == .box ? 1 : 0.45)
                        .disabled(subtitlePrefs.settings.style != .box)
                }
            }
        }
    }

    /// "هكذا ستظهر الترجمة" in his look, on a dark card (TryBox's preview).
    private var subtitlePreview: some View {
        let c = subtitlePrefs.settings.color.rgb
        let text = Text(L("هكذا ستظهر الترجمة"))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b))
            .lineLimit(1)
        return Group {
            switch subtitlePrefs.settings.style {
            case .outline:
                text
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .shadow(color: .black, radius: 0, x: -1, y: -1)
                    .shadow(color: .black, radius: 0, x: 1, y: -1)
                    .shadow(color: .black, radius: 0, x: -1, y: 1)
            case .box:
                text
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(subtitlePrefs.settings.boxOpacity), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            case .shadow:
                text.shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(Color(white: 0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("settings.subPreview")
    }

    private func colorDot(_ c: SubtitleSettings.TextColor, index: Int) -> some View {
        let on = subtitlePrefs.settings.color == c
        let v = c.rgb
        return Button {
            Haptics.tick()
            subtitlePrefs.settings.color = c
        } label: {
            Circle()
                .fill(Color(red: v.r, green: v.g, blue: v.b))
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: Theme.hair))
                .padding(3)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: on ? 2 : 0))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(c.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("settings.subColor.\(index)")
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range)
                .tint(Theme.red)
                .controlSize(.small)
                .accessibilityIdentifier(id)
        }
        .frame(height: 30)
    }

    // MARK: subtitle sync, size, style and timing

    /// QBB2-57: five groups (gap 8 + header 20 + row 30) + the hairline + the sync line (an estimate, never measured).
    private static let subtitleControlsHeight: CGFloat = 336  // 5 × (8 + 20 + 30) + 8 + 38

    private var subtitleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: Theme.hair).padding(.top, 4)
            controlGroup(L("مزامنة تلقائية")) {
                HStack(spacing: 4) {
                    choice(title: L("تشغيل"), on: prefs.autoSync, id: "subs.autoOn", group: "sync") { player.setAutoSync(true) }
                    choice(title: L("إيقاف"), on: !prefs.autoSync, id: "subs.autoOff", group: "sync") { player.setAutoSync(false) }
                    timingButton(icon: "arrow.triangle.2.circlepath", title: L("أعد المزامنة"), id: "subs.resync",
                                 busy: player.syncState == .listening) { player.resync() }
                        .disabled(!prefs.autoSync)
                        .opacity(prefs.autoSync ? 1 : 0.5)
                }
            }
            Text(syncLine)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.text3)
                .lineLimit(2)
                .frame(height: 30, alignment: .topLeading)
                .accessibilityIdentifier("subs.syncState")
            controlGroup(L("الحجم")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                        choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "subs.size.\(size.rawValue)", group: "subs.size") {
                            subtitlePrefs.settings.size = size
                        }
                    }
                }
            }
            // QBB2-22: finer text size (saved), on top of صغير / وسط / كبير.
            controlGroup(L("حجم الخط")) {
                HStack(spacing: 4) {
                    timingButton(icon: "textformat.size.smaller", title: L("أصغر"), id: "subs.font.smaller") {
                        subtitlePrefs.settings.smallerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale <= SubtitleSettings.scaleRange.lowerBound)
                    Text(verbatim: "\(Int((subtitlePrefs.settings.textScale * 100).rounded()))%")
                        .font(Typo.mono(12))
                        .foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: subtitlePrefs.settings.textScale)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 52, height: 30)
                        .accessibilityIdentifier("subs.font.scale")
                    timingButton(icon: "textformat.size.larger", title: L("أكبر"), id: "subs.font.larger") {
                        subtitlePrefs.settings.biggerText()
                    }
                    .disabled(subtitlePrefs.settings.textScale >= SubtitleSettings.scaleRange.upperBound)
                }
            }
            controlGroup(L("الشكل")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                        choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "subs.style.\(style.rawValue)", group: "subs.style") {
                            subtitlePrefs.settings.style = style
                        }
                    }
                }
            }
            controlGroup(L("التوقيت")) {
                HStack(spacing: 4) {
                    timingButton(icon: "minus", title: L("أبكر"), id: "subs.earlier") { player.subtitlesEarlier() }
                    Text(L("%@ ث", player.subtitleTiming.offsetLabel))
                        .font(Typo.mono(12))
                        .foregroundStyle(Theme.text)
                        // QBB2-22: the number rolls to its new value right beside the button (no toast).
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: player.subtitleTiming.offset)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 52, height: 30)
                        .accessibilityIdentifier("subs.offset")
                        .accessibilityValue(player.subtitleTiming.offsetLabel)
                    timingButton(icon: "plus", title: L("أخّر"), id: "subs.later") { player.subtitlesLater() }
                }
            }
        }
    }

    /// One plain line: the sync is automatic; the button only syncs again now (item 42b).
    private var syncLine: String {
        switch player.syncState {
        case .off: return L("المزامنة موقفة. عدّل التوقيت بيدك.")
        case .listening: return L("جارٍ مطابقة الترجمة مع الكلام...")
        case .synced:
            let off = player.subtitleTiming.autoOffset
            guard abs(off) >= 0.05 else { return L("الترجمة مطابقة للكلام تلقائيًا.") }
            return L("تمت المطابقة (%@ ث)", "\u{2066}" + String(format: "%+.1f", off) + "\u{2069}")
        case .needsPlaying: return L("شغّل الفيلم عشان أطابق الترجمة مع الكلام.")
        case .notAddonSubtitle: return L("اختر ترجمة خارجية أول.")
        case .unsure: return L("ما ضبط التوقيت. عدّله بيدك.")
        case .idle: return L("تتطابق الترجمة مع الكلام تلقائيًا.")
        }
    }

    private func controlGroup<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        // QBB2-57: one header look for every group in every list: small, quiet, with a little room above.
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .frame(height: 16)
                .padding(.horizontal, 2)
            content()
        }
    }

    private func sizeTitle(_ s: SubtitleSettings.Size) -> String {
        switch s {
        case .small: return L("صغير")
        case .medium: return L("وسط")
        case .large: return L("كبير")
        }
    }

    private func styleTitle(_ s: SubtitleSettings.Style) -> String {
        switch s {
        case .outline: return L("إطار")
        case .box: return L("خلفية")
        case .shadow: return L("ظل")
        }
    }

    /// One option of a small set (`group` names the set): the white face slides to the new option. QBB2-57: no glass
    /// lens any more (it was glass on the list's glass).
    private func choice(title: String, on: Bool, id: String, group: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button {
            Haptics.tick()
            withAnimation(Motion.snappy) { action() }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background {
                    ZStack {
                        shape.fill(Color.white.opacity(0.08))
                        if on {
                            shape.fill(Color.white).matchedGeometryEffect(id: "choice.\(group)", in: choiceNS)
                        }
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func timingButton(icon: String, title: String, id: String, busy: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 4) {
                ZStack {
                    Image(systemName: icon).font(.system(size: 11, weight: .bold)).opacity(busy ? 0 : 1)
                    if busy { RingSpinner(size: 11) }
                }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
    }

    private func trackRow(name: String, caption: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(on ? Color.black.opacity(0.6) : Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                // QBB2-19 (Liquid Glass UI Checkbox): the mark under a clear glass cap on iOS 26.
                // QBB2-57: a plain check (no glass cap on the list's glass).
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(on ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
    }

    // MARK: stopped after the start

    private var stoppedCard: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 16) {
                PrimaryButton(title: L("مصدر ثاني"), height: 44) { openPanel(.sources) }
                    .frame(width: 180)
                    .accessibilityIdentifier("player.otherSource")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PlayerRoundButton(icon: "xmark", size: 40, label: L("إغلاق")) { close() }
                .accessibilityIdentifier("player.stoppedClose")
                .padding(.horizontal, 12)
                .padding(.top, 4)
        }
        .background(Color.black.opacity(0.6).ignoresSafeArea())
        .screenID("player.stopped")
    }
}

enum PlayerPanel: Equatable { case audio, subtitles, sources, download, settings }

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

/// The sources list over the film (half the screen), for playing or for downloading. Clean rows grouped 4K, 1080p,
/// 720p, lower; the one playing on top under "يعمل الآن"; the best one marked; a row being opened turns a small ring
/// inside itself; one that did not play is dimmed with a few words why (items 12, 13). "4K فقط" narrows the list
/// (item 43). Picking a row closes the list by itself with a slide (14d/14e). X or a sideways swipe closes it.
struct SourcesPanel: View {
    enum Mode { case play, download }

    @ObservedObject var player: PlayerController
    let mode: Mode
    let onClose: () -> Void
    let onPick: (SourceRow) -> Void
    /// QBB2-19: the quality chip's glass namespace when the panel was opened from it (iOS 26 morph), else nil.
    var morph: Namespace.ID? = nil
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @Environment(\.layoutDirection) private var direction
    @State private var drag: CGFloat = 0
    @State private var only4K = false
    /// QBB2-30: "قارن": rows are picked (2-3) instead of played, then shown side by side.
    @State private var comparing = false
    @State private var comparePicks: [String] = []
    @State private var showCompare = false

    private var onLeft: Bool { direction == .rightToLeft }

    var body: some View {
        GeometryReader { geo in
            // QBB2-20: compact side panel (was 42 %, 300-400 pt). QBB2-57: a little narrower again (240-300 pt).
            let w = min(max(geo.size.width * 0.3, 240), 300)
            HStack(spacing: 0) {
                if !onLeft { Spacer(minLength: 0) }
                content
                    .environment(\.layoutDirection, direction)
                    .frame(width: w)
                    .frame(maxHeight: .infinity)
                    .background { sideSurface }
                    .overlay(alignment: onLeft ? .trailing : .leading) {
                        Rectangle().fill(Theme.hairline).frame(width: 0.5).ignoresSafeArea()
                    }
                    .offset(x: drag)
                    .gesture(swipe)
                if onLeft { Spacer(minLength: 0) }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .screenID(mode == .download ? "player.downloadPanel" : "player.sourcesPanel")
    }

    /// QBB2-19: dark Liquid Glass on iOS 26 - carrying the quality chip's id when opened from it, so the chip's glass
    /// pours into the panel - and the frosted dark side before. Same width (42 %, 300-400 pt) and slide.
    @ViewBuilder
    private var sideSurface: some View {
        if #available(iOS 26.0, *) {
            if let morph {
                Color.clear
                    .glassEffect(Glass.regular.tint(GlassSurfaceStyle.playerSide.tint), in: Rectangle())
                    .glassEffectID("player.sources", in: morph)
                    .ignoresSafeArea()
            } else {
                Color.clear
                    .glassEffect(Glass.regular.tint(GlassSurfaceStyle.playerSide.tint), in: Rectangle())
                    .ignoresSafeArea()
            }
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.Site.playerSide
            }
            .environment(\.colorScheme, .dark)
            .ignoresSafeArea()
        }
    }

    private var playing: SourceRow? {
        guard mode == .play, player.phase == .playing || player.phase == .switching else { return nil }
        return player.current
    }

    private var groups: [SourceGroup] {
        var rows = player.rows.filter { $0.id != playing?.id }
        if only4K { rows = rows.filter { $0.tier == .uhd } }
        return SourceList.groups(rows, profile: prefs.data)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(mode == .download ? L("اختر ملف التنزيل") : L("المصادر"))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                if mode == .play { compareChip }
                filterChip
                // QBB2-57: a plain close (no glass button on the panel's glass).
                Button {
                    Haptics.press()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.12), in: Circle())
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("player.sourcesClose")
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = playing {
                        header(L("يعمل الآن"))
                        row(p, id: "source.playing", isCurrent: true)
                    }
                    ForEach(Array(groups.enumerated()), id: \.element.id) { k, g in
                        header(g.tier.label ?? L("أقل"))
                        ForEach(Array(g.rows.enumerated()), id: \.element.id) { j, r in
                            row(r, id: "source.\(k).\(j)", isCurrent: false)
                        }
                    }
                    if player.rows.isEmpty {
                        Text(player.phase == .noMatch ? L("لا توجد مصادر لهذا العنوان في إضافاتك") : L("جارٍ البحث..."))
                            .font(Typo.secondary())
                            .foregroundStyle(Theme.text2)
                            .padding(.top, 8)
                            .padding(.horizontal, 4)
                            .accessibilityIdentifier("sources.none")
                    } else if groups.isEmpty && only4K {
                        Text(L("ما فيه مصدر 4K لهذا العنوان"))
                            .font(Typo.secondary())
                            .foregroundStyle(Theme.text2)
                            .padding(.top, 8)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            if comparing { compareBar }
        }
        .sheet(isPresented: $showCompare) {
            SourceCompareSheet(rows: compareRows, types: player.probedTypes, hdrEligible: HDRSupport.eligible) {
                showCompare = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .glassSheetBackground(Theme.layer1)
            .environment(\.layoutDirection, direction)
        }
    }

    // MARK: QBB2-30: compare

    private var compareRows: [SourceRow] {
        let all = (playing.map { [$0] } ?? []) + player.rows
        return comparePicks.compactMap { id in all.first { $0.id == id } }
    }

    private var compareChip: some View {
        Button {
            Haptics.tick()
            withAnimation(Motion.fade) {
                comparing.toggle()
                comparePicks = []
            }
        } label: {
            Text(comparing ? L("إلغاء") : L("قارن"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(comparing ? Color.black : Color.white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(comparing ? Color.white : Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("sources.compare")
        .accessibilityAddTraits(comparing ? .isSelected : [])
    }

    private var compareBar: some View {
        let n = comparePicks.count
        return Button {
            Haptics.tick()
            showCompare = true
        } label: {
            Text(n >= 2 ? L("قارن %@ مصادر", "\(n)") : L("اختر مصدرين أو ثلاثة"))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(n >= 2 ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(n >= 2 ? Color.white : Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .disabled(n < 2)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityIdentifier("sources.compareShow")
    }

    private func togglePick(_ r: SourceRow) {
        Haptics.tick()
        if let i = comparePicks.firstIndex(of: r.id) {
            comparePicks.remove(at: i)
        } else {
            comparePicks.append(r.id)
            if comparePicks.count > 3 { comparePicks.removeFirst() }
        }
    }

    private var filterChip: some View {
        Button {
            Haptics.tick()
            withAnimation(Motion.fade) { only4K.toggle() }
        } label: {
            Text(L("4K فقط"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(only4K ? Color.black : Color.white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(only4K ? Color.white : Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("sources.only4K")
        .accessibilityAddTraits(only4K ? .isSelected : [])
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.text3)
            .padding(.top, 8)
            .padding(.horizontal, 4)
    }

    private func audioText(_ r: SourceRow) -> String? {
        switch SourceAudio.of(r, original: player.request.item.originalLanguage) {
        case .original: return L("الصوت الأصلي")
        case .dub(let code): return L("مدبلج %@", PlayerController.languageName(code) ?? code.uppercased())
        case .multi: return L("عدة أصوات")
        case .unknown: return nil
        }
    }

    private func reason(_ f: SourceFailure) -> String {
        switch f {
        case .expired: return L("الرابط منتهي")
        case .notVideo: return L("صفحة وليست فيلم")
        case .refused: return L("الخادم رفض")
        case .slow: return L("بطيء جدًا")
        case .broken: return L("ما اشتغل")
        }
    }

    private func row(_ r: SourceRow, id: String, isCurrent: Bool) -> some View {
        let busy = r.url == player.switchingURL
        let failure = isCurrent ? nil : player.failures[r.url]
        let parts = [r.size.map { ByteSize.text($0) }, audioText(r), r.addonName].compactMap { $0 }
        let picked = comparing && comparePicks.contains(r.id)
        let hdrTag = HDRTag.of(r.stream)
        // QBB2-30: the tag is only what the source's name says; a source VLC plays shows it dimmed (it plays as SDR).
        let nameOnly = EngineChoice.pick(url: r.url, contentType: player.probedType(r.url)) == .vlc
        return Button {
            if comparing { togglePick(r); return }
            guard !isCurrent || mode == .download else { return }
            Haptics.tick()
            onPick(r)
        } label: {
            HStack(spacing: 10) {
                // QBB2-16: the add-on's logo at the start of the row.
                ServiceLogo(url: ServiceLogo.addonLogo(r.stream.addonID), letter: String(r.addonName.prefix(1)), size: 22)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(r.qualityLabel ?? L("جودة غير معروفة"))
                            .font(.system(size: 13, weight: .bold))
                        if r.best && !isCurrent {
                            Text(L("الأفضل"))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isCurrent ? Color.white : Color.black)
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .background(isCurrent ? Color.black : Color.white, in: Capsule())
                        }
                        if let hdrTag {
                            Text(hdrTag)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                // QBB2-19 (Liquid Glass UI Badge): HDR / DV as a small glass badge on iOS 26.
                                .glassBadge(Capsule()) { Color.clear }
                                .overlay(Capsule().strokeBorder(isCurrent ? Color.black.opacity(0.4) : Color.white.opacity(0.4), lineWidth: 1))
                                .opacity(nameOnly ? 0.55 : 1)
                                .accessibilityLabel(L("%@ حسب اسم المصدر", hdrTag))
                        }
                    }
                    Text(failure.map { reason($0) } ?? parts.joined(separator: " · "))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCurrent ? Color.black.opacity(0.6) : Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if comparing {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                } else if busy {
                    RingSpinner(dark: isCurrent, size: 18)
                } else if isCurrent {
                    Text(L("يعمل الآن")).font(.system(size: 11, weight: .bold))
                } else if mode == .download {
                    Image(systemName: "arrow.down.circle").font(.system(size: 16, weight: .semibold))
                }
            }
            .foregroundStyle(isCurrent ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(isCurrent ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(failure != nil ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        // QBB2-19: only the row loading now is held; another row can be picked at once (the loading one is let go).
        .disabled(busy && mode == .play)
        .accessibilityIdentifier(id)
        .accessibilityValue(busy ? "loading" : (failure != nil ? "failed" : (isCurrent ? "playing" : "ready")))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .contextMenu { linkMenu(r.url) }
    }

    /// Hold a source: copy or share its link, or open it in an installed outside player (item 38).
    @ViewBuilder
    private func linkMenu(_ url: URL) -> some View {
        Button {
            UIPasteboard.general.url = url
            Haptics.confirm()
        } label: {
            Label(L("نسخ الرابط"), systemImage: "doc.on.doc")
        }
        ShareLink(item: url) {
            Label(L("مشاركة"), systemImage: "square.and.arrow.up")
        }
        ForEach(ExternalPlayer.allCases.filter(\.installed)) { p in
            Button {
                ExternalPlayers.open(p, stream: url)
            } label: {
                Label(L("فتح في %@", p.name), systemImage: "play.rectangle")
            }
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                let toEdge = onLeft ? -v.translation.width : v.translation.width
                drag = onLeft ? -max(0, toEdge) : max(0, toEdge)
            }
            .onEnded { v in
                let toEdge = onLeft ? -v.translation.width : v.translation.width
                let flick = onLeft ? -v.predictedEndTranslation.width : v.predictedEndTranslation.width
                if toEdge > 90 || flick > 260 {
                    onClose()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 1)) { drag = 0 }
                }
            }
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
            shape.fill(.ultraThinMaterial)
            shape.fill(Theme.Site.playerControl)
        }
        .environment(\.colorScheme, .dark)
        // QBB2-19: frosted glass with a one-pixel light rim.
        .overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: Theme.hair))
    }

    static func list<S: Shape>(_ shape: S) -> some View {
        ZStack {
            shape.fill(.thinMaterial)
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
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            ZStack {
                // The icon swaps at once (no cross-fade, no symbol morph: item 16), whatever animation is running.
                Image(systemName: icon)
                    .font(.system(size: (size * 0.4).rounded(), weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.identity)
                    .id(icon)
                    .transition(.identity)
                    .modifier(BounceOnChange(trigger: bounce))
                    .opacity(busy ? 0 : 1)
                    .transaction { $0.animation = nil }
                if busy {
                    RingSpinner(size: (size * 0.36).rounded(), tint: Theme.red)
                }
            }
                .frame(width: size, height: size)
                // QBB2-19: interactive Liquid Glass on iOS 26 (it swells under the finger by itself), frosted before.
                .glassSurface(Circle(), style: .player, interactive: true) { PlayerChrome.glass(Circle()) }
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
    }
}

private struct BounceOnChange: ViewModifier {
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
private struct ClockScrubber: View {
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
    let action: () -> Void

    private var busy: Bool { refreshing || ((live.buffering || startPending) && isPlaying) }

    var body: some View {
        PlayerRoundButton(icon: isPlaying ? "pause.fill" : "play.fill", size: 62,
                          label: isPlaying ? L("إيقاف مؤقت") : L("تشغيل"),
                          busy: busy, action: action)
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
        .padding(.bottom, (raised ? 104 : 26) + CGFloat(settings.lift) * 110)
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
private struct ListScroll: ViewModifier {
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
