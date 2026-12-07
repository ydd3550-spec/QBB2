import SwiftUI

/// QBB2-19: Apple Liquid Glass. On iOS 26 the system glass (`glassEffect`, interactive so it reacts to the finger
/// like water); on older systems the frosted fallback (`SiteGlass`: ultra-thin material, a light sheen at the top and
/// a one-pixel light rim). Icons and text on it stay full white and crisp. CI builds with Xcode 26.3 (iOS 26 SDK).
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive = true

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
        } else {
            content.background {
                ZStack {
                    SiteGlass(shape: shape)
                    if let tint { shape.fill(tint.opacity(0.22)) }
                }
            }
        }
    }

    @available(iOS 26.0, *)
    static func glass(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint.opacity(0.35)) }
        if interactive { g = g.interactive() }
        return g
    }
}

extension View {
    /// Liquid Glass behind this view in `shape` (system glass on iOS 26, frosted material before).
    func liquidGlass<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    /// Groups glass shapes so they blend and morph into each other on iOS 26 (no change before).
    @ViewBuilder
    func liquidGlassGroup(spacing: CGFloat = CGFloat(8)) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}

/// QBB2-19 ("jelly"): a glass button squishes under the finger - a little narrower and shorter with a slight
/// sideways stretch - and springs back with a bounce (response 0.35, damping 0.6). Haptic on touch as before.
struct JellyPressStyle: ButtonStyle {
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(x: configuration.isPressed ? CGFloat(0.97) : CGFloat(1),
                         y: configuration.isPressed ? CGFloat(0.91) : CGFloat(1))
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.press() }
            }
    }
}
