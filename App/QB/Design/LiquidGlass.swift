import SwiftUI

/// QBB2-19: Apple Liquid Glass. On iOS 26 the system glass (`glassEffect`, interactive so it reacts to the finger
/// like water); on older systems the frosted fallback (`SiteGlass`: ultra-thin material, a light sheen at the top and
/// a one-pixel light rim). Icons and text on it stay full white and crisp. CI builds with Xcode 26.3 (iOS 26 SDK).
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive = true

    func body(content: Content) -> some View {
        // Glass turned off ("تقليل الزجاج"): the solid stand-in (SiteGlass draws it when glass is off).
        if Theme.glassOn {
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
        if Theme.glassOn {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}

/// QBB2-19 ("jelly", Liquid Glass UI's Button). QBB2-21: the button squishes under the finger - a little more across
/// than down (0.965 x 0.975, so it reads as jelly, not a plain shrink) - and springs back to 1 with a soft bounce
/// (Motion.Springs.press). Haptic on touch as before.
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
            .scaleEffect(x: swell ? CGFloat(0.965) : CGFloat(1), y: swell ? CGFloat(0.975) : CGFloat(1))
            .opacity(pressed && reduce ? 0.8 : 1)
            .animation(reduce ? Motion.fade : (pressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.Springs.press), value: pressed)
            .onChange(of: configuration.isPressed) { _, down in
                if down && haptic { Haptics.press() }
            }
    }

    /// True when the label's interactive glass does the swelling itself (iOS 26 only).
    static func glassSwells(_ glass: Bool) -> Bool {
        if #available(iOS 26.0, *) { return glass && Theme.glassOn }
        return false
    }
}

/// QBB2-21: a drop shadow for the frosted fallback only. On iOS 26 the system glass draws its own depth, and a
/// .shadow over glass renders it off screen and flattens it (see the tab bar, QBB2-20).
struct GlassFallbackShadow: ViewModifier {
    var radius: CGFloat
    var y: CGFloat

    func body(content: Content) -> some View {
        if Theme.glassOn {
            content
        } else {
            content.shadow(color: .black.opacity(0.5), radius: radius, x: 0, y: y)
        }
    }
}
