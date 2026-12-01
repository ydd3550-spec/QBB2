import SwiftUI
import UIKit

/// Motion system. Sources (guidance only, nothing web is shipped):
/// - transitions.dev token scale (Jakub Antalik), below;
/// - ScreenBench (MIT) springs: --ease cubic-bezier(.16,1,.3,1) "expo out" for reveals and
///   --spring cubic-bezier(.34,1.56,.64,1) ~0.54s back-out for small morphs (Dynamic Island style).
/// transitions.dev:
/// durations stagger 40ms, micro 80ms, quick 150ms, fast 250ms, medium 350ms, slow 400ms, very slow 500ms;
/// main curve "smooth out" cubic-bezier(0.22, 1, 0.36, 1); scales 0.96 (modal), 0.97 (press, toast).
/// App rules on top: no blur anywhere, only opacity + small offset/scale (cheap, GPU-composited),
/// and Reduce Motion turns movement into a plain short fade.
enum Motion {
    enum Duration {
        static let stagger = 0.04
        static let micro = 0.08
        static let quick = 0.15
        static let fast = 0.25
        static let medium = 0.35
        static let slow = 0.40
        static let verySlow = 0.50
    }

    /// cubic-bezier(0.22, 1, 0.36, 1)
    static func smoothOut(_ d: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }

    /// ScreenBench --ease (expo out): long, calm settle for reveals.
    static func expoOut(_ d: Double) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: d) }
    /// ScreenBench --spring: a small overshoot for tiny morphs (toast pop, saved check). Never on big surfaces.
    static var pop: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : .timingCurve(0.34, 1.56, 0.64, 1, duration: 0.54) }

    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Plain cross-fade (content swap, image in).
    static let fade = Animation.easeInOut(duration: Duration.quick)
    static let quickFade = Animation.easeOut(duration: Duration.quick)
    /// Opening surfaces, tab pill, segment pill, position changes.
    static var open: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : smoothOut(Duration.fast) }
    /// Closing surfaces: faster than opening.
    static var close: Animation { smoothOut(Duration.quick) }
    /// Snappy spring for moving pills and toggles (no bounce).
    static var spring: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : .spring(response: 0.32, dampingFraction: 0.88) }
    /// Skeleton to content.
    static let reveal = Animation.easeInOut(duration: Duration.slow)
    /// Hero slide cross-fade.
    static let hero = Animation.easeInOut(duration: Duration.verySlow)

    enum Scale {
        static let modal: CGFloat = 0.96
        static let press: CGFloat = 0.97
        static let card: CGFloat = 0.96
        static let toast: CGFloat = 0.97
    }
}

// MARK: - Button press (transitions.dev "button press": scale 0.97, quick, smooth out)

struct PressStyle: ButtonStyle {
    var scale: CGFloat = Motion.Scale.press
    @Environment(\.accessibilityReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduce ? scale : 1)
            .opacity(configuration.isPressed && reduce ? 0.8 : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.smoothOut(Motion.Duration.fast),
                       value: configuration.isPressed)
    }
}

/// Card tap: a slightly deeper press, so a poster reads as a physical card.
struct CardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? Motion.Scale.card : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.smoothOut(Motion.Duration.fast),
                       value: configuration.isPressed)
    }
}

// MARK: - Transitions

extension AnyTransition {
    /// Modal open/close: scale from 0.96 + fade; opens in 250ms, closes in 150ms.
    static var modal: AnyTransition {
        if Motion.reduceMotion { return .opacity.animation(Motion.fade) }
        return .asymmetric(
            insertion: .scale(scale: Motion.Scale.modal).combined(with: .opacity).animation(Motion.smoothOut(Motion.Duration.fast)),
            removal: .scale(scale: Motion.Scale.modal).combined(with: .opacity).animation(Motion.smoothOut(Motion.Duration.quick)))
    }

    /// Toast: rises 12pt with scale 0.97 + fade; in 350ms, out 250ms.
    static var toast: AnyTransition {
        if Motion.reduceMotion { return .opacity.animation(Motion.fade) }
        return .asymmetric(
            insertion: .offset(y: 12).combined(with: .scale(scale: Motion.Scale.toast)).combined(with: .opacity)
                .animation(Motion.pop),
            removal: .offset(y: 8).combined(with: .opacity).animation(Motion.smoothOut(Motion.Duration.fast)))
    }

    /// Content swap in place (tab content, feed switch): quick cross-fade.
    static var swap: AnyTransition { .opacity.animation(Motion.fade) }
}

// MARK: - Appear (transitions.dev "texts reveal": rise 12pt, 40ms stagger, smooth out; no blur)

private struct RiseIn: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduce ? 0 : 12)
            .onAppear {
                guard !shown else { return }
                let delay = Double(min(index, 8)) * Motion.Duration.stagger
                withAnimation(reduce ? Motion.fade : Motion.expoOut(Motion.Duration.verySlow).delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// One-time staggered rise on first appearance.
    func riseIn(_ index: Int = 0) -> some View { modifier(RiseIn(index: index)) }
}

// MARK: - Toast

/// A short message at the bottom (e.g. "أُضيف إلى صندوقي"), above the tab bar.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack {
                if let message {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.red)
                        Text(message).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 42)
                    .background(Theme.cardHigh, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 6)
                    .transition(.toast)
                    .id(message)
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        guard !Task.isCancelled else { return }
                        self.message = nil
                    }
                }
            }
            .padding(.bottom, 104)
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}
