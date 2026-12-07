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
        return clock.time >= start
    }

    var body: some View {
        let skip = player.ended ? nil : player.segments?.skippable(at: clock.time)
        let next = showNext
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            if next {
                nextButton
                    .transition(.opacity)
            } else if let skip {
                skipButton(skip)
                    .transition(.opacity)
            }
        }
        .padding(.trailing, 24)
        // QBB2-19: clear of the time bar (bottom 6 + chips 36 + 10 + scrubber ~54 = ~106) with a 20 pt gap,
        // lined up with the scrubber's right end; it sat on the bar before.
        .padding(.bottom, raised ? 118 : 24)
        .environment(\.layoutDirection, .leftToRight)
        .animation(Motion.fade, value: skip?.end)
        .animation(Motion.fade, value: next)
        .animation(Motion.fade, value: raised)
        .onChange(of: clock.time) { _, t in tick(t) }
        .onChange(of: player.ended) { _, ended in
            // The film ended while the countdown ran: the next episode now, as the ring promised.
            if ended, nextFrom != nil, !nextDismissed, !nextFired { fire() }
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
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "forward.fill").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .glassSurface(Capsule(), style: .player, interactive: true) { PlayerChrome.glass(Capsule()) }
            .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("player.skipIntro")
        .accessibilityValue(s.kind == .intro ? "intro" : "recap")
    }

    // MARK: next episode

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
                    .frame(width: 34, height: 34)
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
                        Image(systemName: "forward.end.fill").font(.system(size: 10, weight: .heavy))
                    }
                    .frame(width: 22, height: 22)
                    Text(L("الحلقة الجاية"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.black)
                .padding(.leading, 10)
                .padding(.trailing, 14)
                .frame(height: 34)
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
