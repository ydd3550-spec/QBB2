import SwiftUI
import UIKit

/// Motion system. Sources (guidance only, nothing web is shipped):
/// - transitions.dev token scale (Jakub Antalik): stagger 40ms, micro 80ms, quick 150ms, fast 250ms,
///   medium 350ms, slow 400ms, very slow 500ms; curve "smooth out" cubic-bezier(0.22, 1, 0.36, 1);
/// - ScreenBench (MIT): expo-out cubic-bezier(.16,1,.3,1) for reveals, back-out spring for tiny morphs.
/// App rules: no blur anywhere; only opacity, offset, stroke, fill and (on big surfaces) small scale.
/// Small circles never scale (that resamples and softens them): they dim or move instead.
/// Reduce Motion turns movement into a plain short cross-fade.
enum Motion {
    enum Duration {
        static let stagger = 0.04
        static let micro = 0.08
        static let quick = 0.15
        static let fast = 0.25
        static let medium = 0.28
        static let slow = 0.30
        static let verySlow = 0.34
    }

    /// cubic-bezier(0.22, 1, 0.36, 1)
    static func smoothOut(_ d: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
    /// ScreenBench expo out: calm settle for reveals.
    static func expoOut(_ d: Double) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: d) }
    /// Tiny morphs (check mark): quick, no overshoot (QBB2-11 item 5: nothing bounces).
    static var pop: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : .spring(response: 0.22, dampingFraction: 1) }

    /// True when the system setting is on, or when a UI test asks for it (QB_REDUCE_MOTION=1).
    static let forcedReduce = ProcessInfo.processInfo.environment["QB_REDUCE_MOTION"] == "1"
    static var reduceMotion: Bool { forcedReduce || UIAccessibility.isReduceMotionEnabled }
    /// The phone is in Low Power Mode (live: views that read it redraw when it changes; see ThemeStore).
    static var lowPower: Bool { ThemeStore.shared.lowPower }
    /// Heavy, decorative motion (sheens, parallax, the hero's colour wash fading, logo wipes, trailers) runs only
    /// with Reduce Motion off and Low Power off; otherwise those things sit still in their final state.
    static var heavyAllowed: Bool { !reduceMotion && !lowPower }

    /// Named curves (the motion tokens): `standard` for anything that moves into place, `emphasized` for reveals,
    /// `exit` for things leaving, `wash` for slow colour changes behind content.
    enum Curve {
        static func standard(_ d: Double = Duration.fast) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
        static func emphasized(_ d: Double = Duration.verySlow) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: d) }
        static func exit(_ d: Double = Duration.quick) -> Animation { .timingCurve(0.4, 0, 1, 1, duration: d) }
        static let wash = Animation.easeInOut(duration: 0.6)
    }

    static let fade = Animation.easeInOut(duration: Duration.quick)
    static let quickFade = Animation.easeOut(duration: Duration.quick)

    /// QBB2-21 (ProMotion / Apple TV feel): the calibrated springs every moving thing uses. Springs keep their speed
    /// when a new target comes mid-flight (a second tap, a drag that catches a card), so nothing stops and restarts.
    /// Reduce Motion: each token becomes a plain short fade.
    enum Springs {
        /// QBB2-21 (his number, 12:23): ONE spring for drawers, pills, tabs, cards and page transitions - response
        /// 0.36, damping 0.86 (a hint of settle, no wobble). Hero paging, the player scrubber and the download picker
        /// keep their own older springs.
        static let standard = Animation.spring(response: 0.36, dampingFraction: 0.86, blendDuration: 0.25)
        /// Small controls (pills, segments, toggles, chips): the same unified spring.
        static let control = standard
        /// Full pages and cards rising or morphing: the same unified spring.
        static let modal = standard
        /// Press squish coming back to rest (a little softer, so the release reads as elastic).
        static let press = Animation.spring(response: 0.3, dampingFraction: 0.66, blendDuration: 0.1)
        /// The unified spring as a Spring value (for interpolatingSpring with a finger's velocity).
        static let modalSpring = Spring(response: 0.36, dampingRatio: 0.86)
    }

    /// Opening surfaces, tab pill, segment pill, position changes (QBB2-21: a spring, was a 0.25 s curve).
    static var open: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : Springs.standard }
    static var close: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : Springs.control }
    /// QBB2-19: a button swelling under the finger and settling back (a light bounce). Reduce Motion: a fade.
    static var swell: Animation { reduceMotion ? quickFade : Springs.press }
    /// Short, firm spring (response 0.22, no bounce at all: QBB2-11 item 5). QBB2-21: kept as it was for the player
    /// (its scrubber and lists use it; the player is tuned on its own); everything else moved to `control`.
    static var snappy: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : .spring(response: 0.22, dampingFraction: 1) }
    static var spring: Animation { snappy }
    /// QBB2-21: small controls (pills, chips, toggles, check marks) settle on the control spring.
    static var control: Animation { reduceMotion ? .easeOut(duration: Duration.quick) : Springs.control }
    /// Content appearing in place (sections, skeleton → content). Reduce Motion: a fade.
    static var reveal: Animation { reduceMotion ? Animation.easeInOut(duration: Duration.slow) : Springs.standard }
    static let hero = Animation.easeInOut(duration: Duration.verySlow)

    enum Scale {
        static let modal: CGFloat = 0.96
        /// QBB2-21: buttons squish under the finger (0.97) and spring back to 1 (QBB2-19 swelled them to 1.04).
        static let press: CGFloat = 0.97
        /// QBB2-21: cards squish like buttons (0.97 -> 1.0, his 12:23 number; was 0.96).
        static let card: CGFloat = 0.97
    }
}

// MARK: - Haptics (prepared ahead so the first tap has no lag)

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notice = UINotificationFeedbackGenerator()

    static func prepare() {
        light.prepare(); soft.prepare(); rigid.prepare(); selection.prepare(); notice.prepare()
    }
    /// Touch-down on any button or card.
    static func press() { light.impactOccurred(intensity: 0.6); light.prepare() }
    /// A state landed (saved, copied, picked).
    static func confirm() { soft.impactOccurred(intensity: 0.9); soft.prepare() }
    /// QBB2-21: a tab switch - a soft, short impact.
    static func tabSwitch() { soft.impactOccurred(intensity: 0.7); soft.prepare() }
    /// One slot-machine tick.
    static func tick() { selection.selectionChanged(); selection.prepare() }
    static func success() { notice.notificationOccurred(.success); notice.prepare() }
    static func error() { notice.notificationOccurred(.error); notice.prepare() }
    static func thud() { rigid.impactOccurred(intensity: 0.7); rigid.prepare() }
}

// MARK: - Press styles (respond on touch-down, act on release, never delay the action)

/// Big buttons: QBB2-21 squish to 0.97 at once under the finger and spring back to 1 on release (QBB2-19 swelled
/// them to 1.04) + light haptic on touch-down. Inside a ScrollView the system cancels the press as soon as the finger
/// drags, so a squished button never holds up scrolling.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = Motion.Scale.press
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        let reduce = Motion.reduceMotion
        return configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduce ? scale : 1)
            .opacity(configuration.isPressed && reduce ? 0.8 : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.swell, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.press() }
            }
    }
}

/// Small round or icon buttons and pills: no scale (keeps them pixel-sharp) and no move (QBB2-11 item 5: buttons
/// never change position); they dim at once on touch and come back quickly.
struct FlatPressStyle: ButtonStyle {
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(configuration.isPressed ? nil : Motion.quickFade, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.press() }
            }
    }
}

/// Card tap: a slightly deeper press with a darken, so a poster reads as a physical card.
struct CardPressStyle: ButtonStyle {
    /// Off when the button's own action gives the haptic (one tap = one tap feel, never two).
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        let reduce = Motion.reduceMotion
        return configuration.label
            // The whole card frame takes the tap (also the gaps around a Top 10 number), never only drawn pixels.
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduce ? Motion.Scale.card : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            // QBB2-21: squish in quickly, spring back to 1 with a soft settle (was a no-bounce spring).
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.swell, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.press() }
            }
    }
}

// MARK: - Transitions

extension AnyTransition {
    static var modal: AnyTransition {
        if Motion.reduceMotion { return .opacity.animation(Motion.fade) }
        // QBB2-21: in on the modal spring (weightless, retargets if closed mid-flight), out on the control spring.
        return .asymmetric(
            insertion: .scale(scale: Motion.Scale.modal).combined(with: .opacity).animation(Motion.Springs.modal),
            removal: .scale(scale: Motion.Scale.modal).combined(with: .opacity).animation(Motion.Springs.control))
    }

    static var swap: AnyTransition { .opacity.animation(Motion.fade) }

    /// Rises 8pt while fading in (no blur).
    static var rise: AnyTransition {
        if Motion.reduceMotion { return .opacity }
        return .offset(y: 8).combined(with: .opacity)
    }
}

// MARK: - Content that is already there (no entrance animation)

private struct ContentRevealsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False when a page opens with its data already in hand: its content comes up with the card itself, in the
    /// first frame, instead of a second wave of reveals (logo wipe, chip stagger, rating count-up) after the card
    /// has landed. Content that arrives later still reveals.
    var contentReveals: Bool {
        get { self[ContentRevealsKey.self] }
        set { self[ContentRevealsKey.self] = newValue }
    }
}

// MARK: - Appear (texts reveal: rise 12pt, 40ms stagger, expo out)

private struct RiseIn: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.contentReveals) private var reveals

    func body(content: Content) -> some View {
        let reduce = Motion.reduceMotion
        let on = shown || !reveals
        return content
            .opacity(on ? 1 : 0)
            .offset(y: on || reduce ? 0 : 12)
            .onAppear {
                guard !shown, reveals else { return }
                let delay = Double(min(index, 8)) * Motion.Duration.stagger
                withAnimation(reduce ? Motion.fade : Motion.expoOut(Motion.Duration.verySlow).delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// One-time staggered rise on first appearance.
    func riseIn(_ index: Int = 0) -> some View { modifier(RiseIn(index: index)) }
}

// MARK: - Shake (errors shake gently inside the control)

struct ShakeEffect: GeometryEffect {
    var travel: CGFloat = 5
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = travel * sin(animatableData * .pi * 6)
        return ProjectionTransform(CGAffineTransform(translationX: x.rounded(), y: 0))
    }
}

extension View {
    /// Increment `trigger` to play one gentle shake (a cross-fade blink with Reduce Motion).
    func shake(_ trigger: Int) -> some View {
        modifier(ShakeOnChange(trigger: trigger))
    }
}

private struct ShakeOnChange: ViewModifier {
    let trigger: Int
    @State private var value: CGFloat = 0
    @State private var blink = false

    func body(content: Content) -> some View {
        content
            .modifier(ShakeEffect(animatableData: value))
            .opacity(blink ? 0.55 : 1)
            .onChange(of: trigger) { _, _ in
                if Motion.reduceMotion {
                    withAnimation(.easeOut(duration: 0.12)) { blink = true }
                    withAnimation(.easeIn(duration: 0.2).delay(0.12)) { blink = false }
                } else {
                    value = 0
                    withAnimation(.easeOut(duration: 0.36)) { value = 1 }
                }
            }
    }
}

// MARK: - Shimmer (skeletons)

struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if Motion.heavyAllowed {
                    GeometryReader { g in
                        let w = max(g.size.width, 1)
                        LinearGradient(colors: [.clear, Color.white.opacity(0.07), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: w * 0.6, height: g.size.height)
                            .offset(x: phase * w * 1.6 - w * 0.6)
                    }
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard Motion.heavyAllowed else { return }
                phase = 0
                // Two soft sweeps, then the skeleton rests: a sheen that never stops keeps the main thread
                // redrawing every frame (on slower devices it starved the page loading behind it). The first sweep
                // waits a moment, so content that is ready quickly never starts a sweep at all.
                withAnimation(.linear(duration: 1.25).repeatCount(2, autoreverses: false).delay(0.3)) { phase = 1 }
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(Shimmer()) }
}

// MARK: - Sheen (one soft light sweep when a tile appears)

private struct SheenOnce: ViewModifier {
    @State private var x: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if Motion.heavyAllowed {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5, height: g.size.height)
                            .rotationEffect(.degrees(12))
                            .offset(x: x * g.size.width * 1.5)
                    }
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard Motion.heavyAllowed else { return }
                x = -0.6
                withAnimation(.easeInOut(duration: 0.9).delay(0.15)) { x = 1.1 }
            }
    }
}

extension View {
    func sheenOnce() -> some View { modifier(SheenOnce()) }
}

/// Genre tiles: the artwork in its own full colors at all times (it used to be grey until pressed); a press only
/// shrinks the tile a little, with a tap feel.
struct ColorOnPressStyle: ButtonStyle {
    /// Off when the haptic comes with the tap itself (`tapHaptic()`), as for tiles inside scrolling rows.
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduceMotion ? Motion.Scale.card : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.quick) : Motion.swell, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.press() }
            }
    }
}

extension View {
    /// QBB2-15: the light haptic on the tap that opens something (for a NavigationLink, which has no action of its
    /// own), not on touch-down: a finger that lands on a card and then scrolls the row gives no buzz. The press look
    /// still starts on touch-down.
    func tapHaptic() -> some View {
        simultaneousGesture(TapGesture().onEnded { Haptics.press() })
    }
}
