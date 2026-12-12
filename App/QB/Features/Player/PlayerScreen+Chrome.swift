import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: controls

    var controlsLayer: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 110)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).frame(height: 150)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // Mix (IINA look, player.png): the top bar, then ONE floating glass slab at the bottom - the transport
            // and the panel chips on one row, the time bar under them. Same buttons, ids and actions as build 53.
            VStack(spacing: 10) {
                topBar
                Spacer()
                controlSlab
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if player.ended {
                endCard
            }
        }
    }

    /// Mix: the IINA-style control bar - a strong-glass slab (radius 22, at most 650 pt wide, centred): the transport
    /// on the leading side (right in Arabic), the chips (quality / الترجمة / الصوت / الإعدادات) on the other, and
    /// the time bar (elapsed · bar · remaining, left to right as in build 53) under them.
    var controlSlab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if !player.ended {
                    transport
                        .opacity(listOpen ? 0 : 1)
                        .allowsHitTesting(!listOpen)
                }
                Spacer(minLength: 8)
                bottomButtons
                    .fixedSize()
            }
            .frame(height: 44)
            ClockScrubber(clock: player.clock, duration: player.duration, scrub: $scrub) { t in
                player.seek(to: t)
                scheduleHide()
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background { PlayerChrome.slab(RoundedRectangle(cornerRadius: Theme.Radius.l, style: .continuous)) }
        .frame(maxWidth: Self.slabMaxWidth)
        .frame(maxWidth: .infinity)
    }

    /// Mix: the control slab's widest size (player.png: 650 of 844 pt).
    static var slabMaxWidth: CGFloat { 650 }

    /// QBB2-18 (TryBox): the leading corner (right in Arabic) holds the back chevron and the title; the other corner
    /// one glass group - lock, fill/fit, AirPlay (AVPlayer only) - with ONE network chip beside it (TryBox shows its
    /// connection state up to three times; here it is only ever this chip). The title truncates; nothing overlaps.
    var topBar: some View {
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
    var toolGroup: some View {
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
    var externalPlayerItem: some View {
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

    func toolIcon(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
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
    var lockedLayer: some View {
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

    func showLockHint() {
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
    var bottomButtons: some View {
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
        // Mix: in the app's reading order (quality first from the right in Arabic), inside the slab.
        .opacity(listOpen ? 0 : 1)
    }

    /// "4K", "1080p", "720p" for the film playing, else المصادر.
    var qualityTitle: String {
        guard let q = player.quality else { return L("المصادر") }
        return q >= 2000 ? "4K" : "\(q)p"
    }

    func chromeButton(icon: String, title: String, id: String, open: Bool, action: @escaping () -> Void) -> some View {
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

    /// Mix: plain icons inside the slab (no glass on glass), still 44 pt tap targets, left to right as before.
    var transport: some View {
        HStack(spacing: 10) {
            // QBB2-16: the button itself bounces on a tap (before, only the double tap did), and rings when its seek
            // has not landed after a moment.
            PlayerRoundButton(icon: "gobackward.10", size: 44, label: L("رجوع 10 ثواني"), bounce: backBounce,
                              busy: player.seekBusy == -1 && !player.refreshing, plain: true) {
                backBounce += 1
                player.skip(-10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.back10")
            PlayPauseLiveButton(live: player.live, isPlaying: player.isPlaying, refreshing: player.refreshing,
                                startPending: player.startPending, size: 48, plain: true) {
                player.togglePlay()
                scheduleHide()
            }
            PlayerRoundButton(icon: "goforward.10", size: 44, label: L("تقديم 10 ثواني"), bounce: fwdBounce,
                              busy: player.seekBusy == 1 && !player.refreshing, plain: true) {
                fwdBounce += 1
                player.skip(10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.fwd10")
        }
        .environment(\.layoutDirection, .leftToRight)
    }


    /// The end of the film: watch again from the start, or the next episode (item 24).
    var endCard: some View {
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
                // Mix: secondary actions are glass capsules.
                .glassSurface(Capsule(), style: .player, interactive: true) {
                    PlayerChrome.glass(Capsule())
                }
                .contentShape(Capsule())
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
}
