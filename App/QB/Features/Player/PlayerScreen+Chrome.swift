import SwiftUI
import UIKit
import QBKit
import Network

/// Audit 9: part of `PlayerScreen`, moved here unchanged from PlayerScreen.swift (pure move).
extension PlayerScreen {
    // MARK: controls

    var controlsLayer: some View {
        ZStack {
            // Redesign (Pear / Apple TV): no slab - a soft shade at the top and a deeper one at the bottom carry the
            // white controls over any picture.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 130)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 200)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // The transport floats in the middle of the picture as three glass circles (hidden while a list is open
            // or at the end, where the end card takes the middle).
            if !player.ended {
                transport
                    .opacity(listOpen ? 0 : 1)
                    .allowsHitTesting(!listOpen)
            }

            // Top: back and the tools. Bottom: the title on the leading side, the control capsule on the other,
            // and the time bar under both. Same buttons, ids and actions as before.
            VStack(spacing: 10) {
                topBar
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if player.ended {
                endCard
            }
        }
    }

    /// Redesign: the bottom of the controls - the title (and the episode line) on the leading side (right in Arabic),
    /// the one glass capsule of panel buttons on the other, then the time bar across (elapsed · bar · remaining, left
    /// to right as before).
    var bottomBar: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 16) {
                titleBlock
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                controlCapsule
                    .fixedSize()
            }
            .opacity(listOpen ? 0 : 1)
            .allowsHitTesting(!listOpen)
            ClockScrubber(clock: player.clock, duration: player.duration, scrub: $scrub) { t in
                player.seek(to: t)
                scheduleHide()
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: Self.slabMaxWidth)
        .frame(maxWidth: .infinity)
    }

    /// The controls' widest size on a big screen (the bar stays readable on an iPad or a Pro Max).
    static var slabMaxWidth: CGFloat { 880 }

    /// The film's title in the display weight, the episode line under it (Pear: bottom leading).
    var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(request.item.title)
                .font(PlayerKit.font(20, .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 1)
            if let line = PreparingView.episodeLine(request) {
                Text(line)
                    .font(PlayerKit.font(13, .medium))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// QBB2-18 (TryBox): the leading corner (right in Arabic) holds the back chevron (redesign: the title moved to the
    /// bottom, Pear / Apple TV); the other corner one glass group - lock, fill/fit, AirPlay (AVPlayer only) - with ONE network chip beside it (TryBox shows its
    /// connection state up to three times; here it is only ever this chip). The title truncates; nothing overlaps.
    var topBar: some View {
        HStack(spacing: 10) {
            PlayerRoundButton(icon: "chevron.backward", size: 40, label: L("رجوع")) { close() }
                .accessibilityIdentifier("player.close")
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
                    .frame(width: 40, height: 40)
                    .accessibilityLabel("AirPlay")
                    .accessibilityIdentifier("player.airplay")
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        // QBB2-19 (Liquid Glass UI Button Group): one body of interactive glass - the items are plain, and a press on
        // any of them swells the whole body. Redesign: the player's one glass (solid when glass is off).
        .playerGlass(Capsule(), interactive: true)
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
                    .frame(width: 40, height: 40)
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
                .frame(width: 40, height: 40)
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
                        Text(L("فتح القفل")).font(PlayerKit.font(14, .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .playerGlass(Capsule(), interactive: true)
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

    /// Redesign: one glass capsule of panel buttons (Pear's controls pill), in reading order (first on the right in
    /// Arabic): the quality (opens the sources), الصوت والترجمة (one panel for both, Apple TV / Infuse), then
    /// الإعدادات. Same ids as the old chips: the merged button keeps the subtitles button's id; the audio id lives on
    /// the audio section inside the panel.
    var controlCapsule: some View {
        HStack(spacing: 2) {
            capsuleItem(icon: "rectangle.stack.fill", title: qualityTitle, id: "player.sources", open: panel == .sources) {
                openPanel(.sources)
            }
            capsuleDivider
            capsuleItem(icon: "captions.bubble.fill", title: L("الصوت والترجمة"), id: "player.subtitles",
                        open: panel == .subtitles || panel == .audio) {
                openPanel(.subtitles)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                subtitleButton = r
                audioButton = r
            }
            capsuleDivider
            capsuleItem(icon: "gearshape.fill", title: L("الإعدادات"), id: "player.settings", open: panel == .settings) {
                openPanel(.settings)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsButton = $0 }
        }
        .padding(.horizontal, 4)
        .frame(height: 46)
        .playerGlass(Capsule(), interactive: true)
    }

    /// A hairline between two items of the capsule.
    var capsuleDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: Theme.hair, height: 18)
            .accessibilityHidden(true)
    }

    /// "4K", "1080p", "720p" for the film playing, else المصادر.
    var qualityTitle: String {
        guard let q = player.quality else { return L("المصادر") }
        return q >= 2000 ? "4K" : "\(q)p"
    }

    /// One item of the control capsule: an icon and a short label, plain on the capsule's glass (no glass on glass),
    /// a 44 pt tap target. While its panel is open it reads as pressed in.
    func capsuleItem(icon: String, title: String, id: String, open: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(PlayerKit.font(13, .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 38)
            .background(open ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    /// Redesign (Pear / Apple TV): back 10 · play / pause · forward 10 as glass circles in the middle of the picture,
    /// left to right as before. The middle one is the biggest.
    var transport: some View {
        HStack(spacing: 40) {
            // QBB2-16: the button itself bounces on a tap. Bug fix (stage 2): the skip buttons never show a ring and
            // never change - a seek that has not landed, a reload, a stall: every busy state rings on the play button
            // in the middle, so back 10 · play · forward 10 keep their places and their icons.
            PlayerRoundButton(icon: "gobackward.10", size: 56, label: L("رجوع 10 ثواني"), bounce: backBounce) {
                backBounce += 1
                player.skip(-10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.back10")
            PlayPauseLiveButton(live: player.live, isPlaying: player.isPlaying, refreshing: player.refreshing,
                                startPending: player.startPending, seeking: player.seekBusy != 0, size: 74) {
                player.togglePlay()
                scheduleHide()
            }
            PlayerRoundButton(icon: "goforward.10", size: 56, label: L("تقديم 10 ثواني"), bounce: fwdBounce) {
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
                .frame(height: 48)
                // Secondary actions are the player's glass capsules (solid when glass is off).
                .playerGlass(Capsule(), interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .frame(width: 190)
            .accessibilityIdentifier("player.replay")
            // QBB2-22: never after a give-up on a dead link (AwayRecovery): only at the episode's real end.
            if player.nextEpisode != nil, player.realEnd {
                PrimaryButton(title: L("الحلقة التالية"), icon: "forward.end.fill", height: 48) { playNext() }
                    .frame(width: 190)
                    .accessibilityIdentifier("player.nextEpisode")
            }
        }
        .screenID("player.endCard")
    }
}
