import SwiftUI
import QBKit

/// QBB2-16: "تخطي المقدمة" / "تخطي الملخص" and "الحلقة الجاية", bottom-trailing over the film.
/// - Skip: shown while the playhead is inside a known intro (or recap); a tap jumps to its end. Hidden when the
///   episode has no data. With "تخطي المقدمة تلقائياً" on, a known intro is skipped by itself (once per intro).
/// - Next episode (series): appears at the credits (or the last 30 s when they are not known) with a 10 s ring inside
///   the button that counts with the film (a pause holds it); when it runs out the next episode plays. A tap plays
///   it now; the small × hides it for this episode. Going back before that point lets it come again. The end card
///   stays as it was (this button is gone once the film has ended).
/// Follows the playing second itself (PlayerClock), so the controls are not rebuilt on every tick.
/// QBB2-22: the skip pill shows only inside the intro / recap window, with a thin line of how far into it the film
/// is; the next-episode card comes in the last 15 s (or at the credits), shows which episode and the seconds left,
/// and only ever at a real end of a healthy film (NextEpisodePrompt.allowed: never while the link is being opened
/// again, never after an "ended" with time left; the end-of-film auto-play needs PlayerController.realEnd).
struct PlayerSegmentsLayer: View {
    @ObservedObject var player: PlayerController
    @ObservedObject var clock: PlayerClock
    /// The controls are showing (the buttons sit above the time bar then).
    let raised: Bool
    let onNext: () -> Void
    @ObservedObject private var prefs = PlaybackPrefs.shared
    @State private var autoSkipped: Set<Double> = []
    @State private var nextFrom: Double?
    @State private var nextDismissed = false
    @State private var nextFired = false

    private var promptStart: Double? {
        guard player.nextEpisode != nil else { return nil }
        return NextEpisodePrompt.start(segments: player.segments, duration: player.duration)
    }

    private var showNext: Bool {
        guard !player.ended, !nextDismissed, !nextFired, let start = promptStart else { return false }
        return clock.time >= start && nextAllowed(clock.time)
    }

    private func nextAllowed(_ t: Double) -> Bool {
        guard player.phase == .playing else { return false }
        return NextEpisodePrompt.allowed(time: t, duration: player.duration,
                                         creditsStart: player.segments?.creditsStart(duration: player.duration),
                                         reopening: player.isReopening)
    }

    private var pillIn: AnyTransition {
        Motion.reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity)
    }

    var body: some View {
        let skip = player.ended ? nil : player.segments?.skippable(at: clock.time)
        let next = showNext
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            if next {
                nextButton
                    .transition(pillIn)
            } else if let skip {
                skipButton(skip)
                    .transition(pillIn)
            }
        }
        .padding(.trailing, 24)
        // QBB2-19: clear of the time bar (bottom 6 + chips 36 + 10 + scrubber ~54 = ~106) with a 20 pt gap,
        // lined up with the scrubber's right end; it sat on the bar before.
        // Mix: above the control slab (~120 pt) with a gap.
        .padding(.bottom, raised ? 136 : 24)
        .environment(\.layoutDirection, .leftToRight)
        .animation(Motion.fade, value: skip?.end)
        .animation(Motion.fade, value: next)
        .animation(Motion.fade, value: raised)
        .onChange(of: clock.time) { _, t in tick(t) }
        .onChange(of: player.ended) { _, ended in
            // The film ended while the countdown ran: the next episode now, as the ring promised.
            // QBB2-22: only a real end (never a give-up on a dead link).
            if ended, player.realEnd, nextFrom != nil, !nextDismissed, !nextFired { fire() }
        }
    }

    // MARK: skip

    private func skipButton(_ s: (kind: EpisodeSegments.Skip, end: Double)) -> some View {
        Button {
            Haptics.press()
            player.seek(to: s.end)
        } label: {
            HStack(spacing: 8) {
                Text(s.kind == .intro ? L("تخطي المقدمة") : L("تخطي الملخص"))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "forward.fill").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            // QBB2-22: a hairline along the bottom of the pill shows how far into the intro the film is.
            .overlay(alignment: .bottom) {
                GeometryReader { g in
                    Capsule()
                        .fill(Color.white.opacity(0.55))
                        .frame(width: g.size.width * CGFloat(player.segments?.skipProgress(at: clock.time) ?? 0), height: 2)
                        .animation(.linear(duration: 0.3), value: clock.time)
                }
                .frame(height: 2)
                .padding(.horizontal, 18)
                .padding(.bottom, 5)
                .allowsHitTesting(false)
            }
            .glassSurface(Capsule(), style: .player, interactive: true) { PlayerChrome.glass(Capsule()) }
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("player.skipIntro")
        .accessibilityValue(s.kind == .intro ? "intro" : "recap")
    }

    // MARK: next episode

    @Environment(\.layoutDirection) private var direction

    /// Seconds before the next episode plays by itself.
    private var secondsLeft: Int {
        Int((NextEpisodePrompt.countdown * (1 - countdown)).rounded(.up))
    }

    private var nextLine: String? {
        guard let n = player.nextEpisode else { return nil }
        return L("الموسم %@ · الحلقة %@", "\(n.season)", "\(n.episode)")
    }

    private var countdown: Double {
        guard let from = nextFrom else { return 0 }
        return min(1, max(0, (clock.time - from) / NextEpisodePrompt.countdown))
    }

    private var nextButton: some View {
        HStack(spacing: 8) {
            Button {
                nextDismissed = true
                Haptics.tick()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .glassSurface(Circle(), style: .player, interactive: true) { PlayerChrome.glass(Circle()) }
                    .contentShape(Circle())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityLabel(L("إخفاء"))
            .accessibilityIdentifier("player.nextEpisode.dismiss")
            Button {
                Haptics.confirm()
                fire()
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.black.opacity(0.18), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: countdown)
                            .stroke(Color.black, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.3), value: countdown)
                        Text(verbatim: "\(secondsLeft)")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .contentTransition(.identity)
                    }
                    .frame(width: 28, height: 28)
                    // QBB2-22: which episode comes, as a small card (RTL text inside).
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("الحلقة الجاية"))
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                        if let line = nextLine {
                            Text(line)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.black.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    .environment(\.layoutDirection, direction)
                    Image(systemName: "forward.end.fill").font(.system(size: 12, weight: .heavy))
                }
                .foregroundStyle(.black)
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .frame(height: 46)
                .background(Color.white, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityIdentifier("player.nextEpisode")
            .accessibilityValue("\(Int((countdown * NextEpisodePrompt.countdown).rounded()))")
        }
    }

    // MARK: following the film

    private func tick(_ t: Double) {
        guard player.phase == .playing, !player.ended else { return }
        // Automatic skip (his setting): each known intro once; going back into it later plays it.
        if prefs.autoSkipIntro, let s = player.segments?.skippable(at: t), s.kind == .intro, !autoSkipped.contains(s.end) {
            autoSkipped.insert(s.end)
            player.seek(to: s.end)
            return
        }
        guard let start = promptStart else { return }
        // QBB2-22: a reopen or an early "ended" holds the countdown where it is.
        if t >= start, !nextAllowed(t) { return }
        if t < start - 1 {
            // He went back before the credits: the button may come again.
            nextFrom = nil
            nextDismissed = false
            return
        }
        guard t >= start, !nextDismissed, !nextFired else { return }
        if let from = nextFrom, t >= from {
            if t - from >= NextEpisodePrompt.countdown { fire() }
        } else {
            nextFrom = t
        }
    }

    private func fire() {
        guard !nextFired, player.nextEpisode != nil else { return }
        nextFired = true
        onNext()
    }
}
