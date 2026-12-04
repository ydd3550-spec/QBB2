import SwiftUI
import UIKit
import QBKit

/// The player: the preparing screen first, then the film in landscape with clean controls.
struct PlayerScreen: View {
    let request: PlaybackRequest
    @EnvironmentObject private var app: AppState
    @StateObject private var player: PlayerController
    @ObservedObject private var subtitlePrefs = SubtitlePrefs.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var direction
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    /// The list open over the film (one at a time): sound, subtitles, or the sources side panel.
    @State private var panel: PlayerPanel?
    @State private var scrub: Double?
    /// Double tap on a side: the 10 s button on that side answers with a small bounce of its icon.
    @State private var backBounce = 0
    @State private var fwdBounce = 0
    @State private var lastTap: (side: Int, at: Date)?
    @State private var leaving = false
    /// Where the الصوت and الترجمة buttons are (the lists grow out of them and fold back into them).
    @State private var audioButton: CGRect = .zero
    @State private var subtitleButton: CGRect = .zero

    init(request: PlaybackRequest) {
        self.request = request
        _player = StateObject(wrappedValue: PlayerController(request: request))
    }

    private var preparing: Bool { player.phase != .playing && player.phase != .stopped }
    private var listOpen: Bool { panel == .audio || panel == .subtitles }

    var body: some View {
        ZStack {
                Color.black.ignoresSafeArea()
                VideoSurface(view: player.container)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                if player.phase == .playing {
                    gestureLayer
                    // The add-on subtitle line: always above the scrubber and the buttons, never under them.
                    SubtitleOverlay(text: player.subtitleLine, settings: subtitlePrefs.settings, raised: controls)
                        .allowsHitTesting(false)
                    if player.buffering && !controls {
                        RingSpinner(size: 34)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            .accessibilityIdentifier("player.bufferRing")
                    }
                    if controls {
                        controlsLayer
                            .transition(.opacity)
                    }
                    if listOpen {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { closePanel() }
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                    // The lists are placed in screen points (left to right), on the button they grew out of.
                    GeometryReader { g in
                        ZStack(alignment: .topLeading) {
                            if panel == .audio {
                                trackList(kind: .audio, anchor: audioButton, screen: g.size)
                            }
                            if panel == .subtitles {
                                trackList(kind: .subtitles, anchor: subtitleButton, screen: g.size)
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
                if panel == .sources {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closePanel() }
                        .transition(.opacity)
                        .zIndex(3)
                        .accessibilityHidden(true)
                    SourcesPanel(player: player, onClose: closePanel)
                        .transition(Motion.reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        .zIndex(4)
                }
        }
        .animation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.5), value: preparing)
        .animation(Motion.fade, value: controls)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if !app.addons.enabled.isEmpty || request.direct != nil { Orientation.set(.landscape) }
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
                // A source he picked from the failure screen now plays: the list is done.
                if panel == .sources { closePanel() }
            }
        }
        .onChange(of: player.isPlaying) { _, playing in
            if playing { scheduleHide() } else { hideTask?.cancel(); controls = true }
        }
        .screenID("player.screen")
        // Why each link ended (for the UI tests and logs; the container itself is never read out).
        .accessibilityValue(player.tryLog.joined(separator: " | "))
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

    // MARK: panels

    private func openPanel(_ p: PlayerPanel) {
        hideTask?.cancel()
        Haptics.press()
        let anim: Animation = Motion.reduceMotion ? Motion.fade : .spring(response: 0.36, dampingFraction: 0.86)
        withAnimation(anim) { panel = p }
    }

    /// The sound and subtitle lists fold back into their button like a Mac window going to the Dock (Reduce
    /// Motion: a fade); the sources panel slides back to its edge.
    private func closePanel() {
        let anim: Animation = Motion.reduceMotion ? Motion.fade : .timingCurve(0.55, 0, 0.3, 1, duration: 0.42)
        withAnimation(anim) { panel = nil }
        scheduleHide()
    }

    // MARK: controls visibility

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, player.isPlaying, panel == nil, scrub == nil else { return }
            controls = false
        }
    }

    private func toggleControls() {
        controls.toggle()
        if controls { scheduleHide() }
    }

    // MARK: gestures: one tap shows or hides the controls at once (no waiting to see if a second tap comes); a second
    // tap on the same side within 0.3 s jumps 10 s (physical sides) and keeps the controls up, its button's icon
    // answering with a small bounce. Each further quick tap jumps another 10 s.

    private var gestureLayer: some View {
        HStack(spacing: 0) {
            side(-1)
            side(1)
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
    }

    private func side(_ dir: Int) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { tapped(dir) }
    }

    private func tapped(_ dir: Int) {
        let now = Date()
        if let l = lastTap, l.side == dir, now.timeIntervalSince(l.at) < 0.3 {
            lastTap = (dir, now)
            Haptics.press()
            player.skip(Double(dir) * 10)
            if dir < 0 { backBounce += 1 } else { fwdBounce += 1 }
            if !controls { withAnimation(Motion.fade) { controls = true } }
            scheduleHide()
            return
        }
        lastTap = (dir, now)
        toggleControls()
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
                .opacity(listOpen ? 0 : 1)
                .allowsHitTesting(!listOpen)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            // One close button on screen at a time: while a list is open, its own X is the only one.
            PlayerRoundButton(icon: "xmark", size: 40, label: L("إغلاق")) { close() }
                .accessibilityIdentifier("player.close")
                .opacity(listOpen ? 0 : 1)
                .allowsHitTesting(!listOpen)
                .accessibilityHidden(listOpen)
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
            .opacity(listOpen ? 0 : 1)
            Spacer(minLength: 12)
            if player.subtitles.count > 1 {
                chromeButton(icon: "captions.bubble.fill", title: L("الترجمة"), id: "player.subtitles", open: panel == .subtitles) {
                    openPanel(.subtitles)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { subtitleButton = $0 }
            }
            // Only when the file has more than one sound track (nothing to choose otherwise).
            if player.audioTracks.count > 1 {
                chromeButton(icon: "speaker.wave.2.fill", title: L("الصوت"), id: "player.audio", open: panel == .audio) {
                    openPanel(.audio)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { audioButton = $0 }
            }
        }
    }

    private func chromeButton(icon: String, title: String, id: String, open: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(PlayerChrome.glass(RoundedRectangle(cornerRadius: 12, style: .continuous)))
            // The list covers its own button while open (it grew out of it).
            .opacity(open ? 0 : 1)
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityIdentifier(id)
    }

    private var transport: some View {
        HStack(spacing: 56) {
            PlayerRoundButton(icon: "gobackward.10", size: 52, label: L("رجوع 10 ثواني"), bounce: backBounce) {
                player.skip(-10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.back10")
            // The icon shows what he chose (never the player's flickering state); while it buffers, the site's ring
            // turns inside the same button.
            PlayerRoundButton(icon: player.isPlaying ? "pause.fill" : "play.fill", size: 72,
                              label: player.isPlaying ? L("إيقاف مؤقت") : L("تشغيل"),
                              busy: player.buffering && player.isPlaying) {
                player.togglePlay()
                scheduleHide()
            }
            .accessibilityIdentifier("player.playPause")
            .accessibilityValue(player.buffering && player.isPlaying ? "busy" : "idle")
            PlayerRoundButton(icon: "goforward.10", size: 52, label: L("تقديم 10 ثواني"), bounce: fwdBounce) {
                player.skip(10)
                scheduleHide()
            }
            .accessibilityIdentifier("player.fwd10")
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: sound and subtitle lists: small, grown out of their button, one close button, no shadow, no scroll bar

    private enum ListKind { case audio, subtitles }

    private static let listWidth: CGFloat = 288

    private func trackList(kind: ListKind, anchor: CGRect, screen: CGSize) -> some View {
        let rows = kind == .audio ? player.audioTracks.count : player.subtitles.count
        let rowH: CGFloat = 44
        // Physical placement: the list's corner sits on its button's corner, on the side the button is on.
        let onLeft = anchor.midX < screen.width / 2
        let x0 = onLeft ? anchor.minX : anchor.maxX - Self.listWidth
        let left = min(max(8, x0), max(8, screen.width - Self.listWidth - 8))
        let top = max(8, anchor.minY)
        // Subtitles: the tracks, then size, style and timing under them, in one scrolling list.
        let content = CGFloat(rows) * (rowH + 4) + (kind == .subtitles ? Self.subtitleControlsHeight : 0)
        let listH = min(content, max(120, screen.height - top - 8 - (14 + 30 + 10 + 14)))
        let panelH: CGFloat = rows <= 1 && kind == .audio ? 112 : 14 + 30 + 10 + listH + 14
        let unit = UnitPoint(x: (anchor.midX - left) / Self.listWidth, y: (anchor.midY - top) / max(1, panelH))
        return list(kind: kind, listHeight: listH, rows: rows)
            .environment(\.layoutDirection, direction)
            .frame(width: Self.listWidth, height: panelH, alignment: .top)
            .background(PlayerChrome.list(RoundedRectangle(cornerRadius: 20, style: .continuous)))
            .compositingGroup()
            .position(x: left + Self.listWidth / 2, y: top + panelH / 2)
            .transition(.modifier(active: GenieFold(progress: 0, anchor: unit, reduce: Motion.reduceMotion),
                                  identity: GenieFold(progress: 1, anchor: unit, reduce: Motion.reduceMotion)))
            .zIndex(1)
    }

    @ViewBuilder
    private func list(kind: ListKind, listHeight: CGFloat, rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(kind == .audio ? L("الصوت") : L("الترجمة"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                PlayerRoundButton(icon: "xmark", size: 28, label: L("إغلاق")) { closePanel() }
                    .frame(width: 30, height: 30)
                    .accessibilityIdentifier(kind == .audio ? "player.audioClose" : "player.subtitlesClose")
            }
            .frame(height: 30)
            if kind == .audio && rows <= 1 {
                Text(L("هذا الملف فيه صوت واحد"))
                    .font(Typo.secondary())
                    .foregroundStyle(Theme.text2)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        if kind == .audio {
                            ForEach(Array(player.audioTracks.enumerated()), id: \.element.id) { i, t in
                                trackRow(name: t.name, caption: nil, on: t.id == player.currentAudio) {
                                    player.selectAudio(t.id)
                                }
                                .accessibilityIdentifier("audio.track.\(i)")
                            }
                        } else {
                            ForEach(Array(player.subtitles.enumerated()), id: \.element.id) { i, t in
                                trackRow(name: t.name, caption: t.from, on: t.id == player.currentSubtitle) {
                                    player.selectSubtitle(t)
                                }
                                .accessibilityIdentifier("subs.track.\(i)")
                            }
                            subtitleControls
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: listHeight)
            }
        }
        .padding(14)
        .screenID(kind == .audio ? "player.audioSheet" : "player.subtitleSheet")
    }

    // MARK: subtitle size, style and timing (inside the subtitles list; each choice shows at once on the film)

    private static let subtitleControlsHeight: CGFloat = 3 * (8 + 16 + 6 + 36) + 8

    private var subtitleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.top, 4)
            controlGroup(L("الحجم")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Size.allCases, id: \.self) { size in
                        choice(title: sizeTitle(size), on: subtitlePrefs.settings.size == size, id: "subs.size.\(size.rawValue)") {
                            subtitlePrefs.settings.size = size
                        }
                    }
                }
            }
            controlGroup(L("الشكل")) {
                HStack(spacing: 4) {
                    ForEach(SubtitleSettings.Style.allCases, id: \.self) { style in
                        choice(title: styleTitle(style), on: subtitlePrefs.settings.style == style, id: "subs.style.\(style.rawValue)") {
                            subtitlePrefs.settings.style = style
                        }
                    }
                }
            }
            controlGroup(L("التوقيت")) {
                HStack(spacing: 4) {
                    timingButton(icon: "minus", title: L("أبكر"), id: "subs.earlier") { player.subtitlesEarlier() }
                    Text(L("%@ ث", player.subtitleTiming.offsetLabel))
                        .font(Typo.mono(13))
                        .foregroundStyle(Theme.text)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(width: 64, height: 36)
                        .accessibilityIdentifier("subs.offset")
                        .accessibilityValue(player.subtitleTiming.offsetLabel)
                    timingButton(icon: "plus", title: L("أخّر"), id: "subs.later") { player.subtitlesLater() }
                }
            }
        }
    }

    private func controlGroup<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .frame(height: 16)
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

    /// One choice of three: white when picked (the list's own check style), never moving.
    private func choice(title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(on ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func timingButton(icon: String, title: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityIdentifier(id)
    }

    /// One row, flush with the list's edges: name (and where it came from), a check on the one playing.
    private func trackRow(name: String, caption: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 14, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(on ? Color.black.opacity(0.6) : Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(on ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle())
    }

    // MARK: stopped after the reveal: same calm ending as the failure screen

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

enum PlayerPanel: Equatable { case audio, subtitles, sources }

/// macOS-style fold: the list shrinks into the point it came from (its button), narrowing slower than it
/// shortens, and fades only at the very end. No blur. Reduce Motion: a plain fade.
private struct GenieFold: ViewModifier, Animatable {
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

/// "مصدر ثاني": the sources as a side panel over the film (about half the screen), in batches. Each row: the quality
/// on top and the add-on under it, a check on the one playing. "جرّب مصدر ثاني" adds the next batch, searching inside
/// the button; when there is nothing more it says so in grey and rests. X or a sideways swipe closes the panel only.
struct SourcesPanel: View {
    @ObservedObject var player: PlayerController
    let onClose: () -> Void
    @Environment(\.layoutDirection) private var direction
    @State private var searching = false
    @State private var noMore = false
    @State private var drag: CGFloat = 0

    /// On the trailing side of his language (left in Arabic), laid out in screen points so the swipe is physical.
    private var onLeft: Bool { direction == .rightToLeft }

    var body: some View {
        GeometryReader { geo in
            let w = min(max(geo.size.width * 0.5, 320), 460)
            HStack(spacing: 0) {
                if !onLeft { Spacer(minLength: 0) }
                content
                    .environment(\.layoutDirection, direction)
                    .frame(width: w)
                    .frame(maxHeight: .infinity)
                    .background {
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            Theme.Site.playerSide
                        }
                        .environment(\.colorScheme, .dark)
                        .ignoresSafeArea()
                    }
                    .overlay(alignment: onLeft ? .trailing : .leading) {
                        Rectangle().fill(Theme.hairline).frame(width: 0.5).ignoresSafeArea()
                    }
                    .offset(x: drag)
                    .gesture(swipe)
                if onLeft { Spacer(minLength: 0) }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .screenID("player.sourcesPanel")
    }

    private var current: AddonStream? {
        player.batches.joined().first { $0.url == player.currentURL }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("المصادر"))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text(current.map { "\(SourceBatches.qualityLabel($0.quality)) · \($0.addonName)" } ?? " ")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
                Spacer()
                PlayerRoundButton(icon: "xmark", size: 30, label: L("إغلاق")) { onClose() }
                    .frame(width: 32, height: 32)
                    .accessibilityIdentifier("player.sourcesClose")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(player.shownSources.enumerated()), id: \.offset) { k, batch in
                        Text(L("المصدر %@", "\(k + 1)"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text3)
                            .padding(.top, k == 0 ? 2 : 10)
                            .padding(.horizontal, 4)
                        ForEach(Array(batch.enumerated()), id: \.element.id) { j, s in
                            row(s, id: "source.\(k).\(j)")
                        }
                    }
                    moreButton
                        .padding(.top, 10)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
    }

    private func row(_ s: AddonStream, id: String) -> some View {
        let on = s.url == player.currentURL && player.phase == .playing
        let busy = s.url == player.switchingURL
        let failed = player.failedURLs.contains(s.url) && !on
        return Button {
            Haptics.tick()
            player.pick(s)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SourceBatches.qualityLabel(s.quality))
                        .font(.system(size: 15, weight: .bold))
                    Text(s.addonName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(on ? Color.black.opacity(0.6) : Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if busy {
                    RingSpinner(dark: on)
                } else if on {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                }
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(on ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(failed ? 0.55 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FlatPressStyle())
        .disabled(player.switchingURL != nil)
        .accessibilityIdentifier(id)
    }

    /// Searches inside itself; at the end it turns into grey words and rests (no toast, no popup).
    private var moreButton: some View {
        Button {
            guard !searching, !noMore else { return }
            Haptics.press()
            searching = true
            Task {
                let more = await player.moreSources()
                searching = false
                if !more { withAnimation(Motion.fade) { noMore = true } }
            }
        } label: {
            HStack(spacing: 8) {
                if searching {
                    RingSpinner(dark: true)
                    Text(L("جارٍ البحث..."))
                } else {
                    Text(L("جرّب مصدر ثاني"))
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(noMore ? Theme.text3 : Color.black)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(noMore ? Color.white.opacity(0.1) : Color.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .opacity(noMore ? 0.7 : 1)
            .animation(Motion.fade, value: searching)
        }
        .buttonStyle(FlatPressStyle())
        .disabled(noMore || searching)
        .accessibilityIdentifier("player.moreSources")
        .accessibilityValue(noMore ? "end" : (searching ? "searching" : "ready"))
    }

    /// A sideways swipe toward the edge it came from closes it (screen points: the panel sits in a left-to-right layer).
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
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                }
            }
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
                Image(systemName: icon)
                    .font(.system(size: (size * 0.4).rounded(), weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.identity)
                    .modifier(BounceOnChange(trigger: bounce))
                    .opacity(busy ? 0 : 1)
                if busy {
                    RingSpinner(size: (size * 0.36).rounded())
                }
            }
                .frame(width: size, height: size)
                .background(PlayerChrome.glass(Circle()))
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle())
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

/// The add-on subtitle line, drawn by the app: white text only (black and white rule) with his size and style,
/// centred near the bottom, lifted above the scrubber while the controls show. Arabic lines read right to left.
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
                    .accessibilityValue("\(settings.size.rawValue) \(settings.style.rawValue)")
            }
        }
        .padding(.bottom, raised ? 104 : 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .horizontal)
        .animation(Motion.reduceMotion ? nil : Motion.smoothOut(0.3), value: raised)
    }

    private static func rtl(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
    }

    @ViewBuilder
    private func line(_ text: String) -> some View {
        let size = CGFloat(settings.size.points)
        let label = Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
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
            label
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .shadow:
            label
                .shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
        }
    }
}
