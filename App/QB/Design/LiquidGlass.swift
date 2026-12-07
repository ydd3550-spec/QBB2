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

/// QBB2-19 ("jelly", Liquid Glass UI's Button): a button swells under the finger - a little wider than tall, about
/// 6 % - and springs back with the same bounce as before (response 0.35, damping 0.6). Haptic on touch as before.
/// `glass`: the label already wears interactive system glass, which swells by itself on iOS 26, so the style adds
/// no scale of its own there (never two effects at once). Reduce Motion: no swell, a light dim instead.
struct JellyPressStyle: ButtonStyle {
    var haptic = true
    var glass = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed: Bool = configuration.isPressed
        let reduce: Bool = Motion.reduceMotion
        let swell: Bool = pressed && !reduce && !JellyPressStyle.glassSwells(glass)
        return configuration.label
            .contentShape(Rectangle())
            .scaleEffect(x: swell ? CGFloat(1.06) : CGFloat(1), y: swell ? CGFloat(1.04) : CGFloat(1))
            .opacity(pressed && reduce ? 0.8 : 1)
            .animation(reduce ? Motion.fade : .spring(response: 0.35, dampingFraction: 0.6), value: pressed)
            .onChange(of: configuration.isPressed) { _, down in
                if down && haptic { Haptics.press() }
            }
    }

    /// True when the label's interactive glass does the swelling itself (iOS 26 only).
    static func glassSwells(_ glass: Bool) -> Bool {
        if #available(iOS 26.0, *) { return glass }
        return false
    }
}
