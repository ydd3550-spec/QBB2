import SwiftUI

/// Design tokens (DESIGN.md, 2026-12-01): BLACK AND WHITE ONLY. True black base, layered neutral greys for
/// depth, white text and white accents. No hue anywhere in the interface; only posters, photos and trailers
/// keep their own colors.
enum Theme {
    static let bg = Color.black
    /// The accent is white (selected states, indicators, rings); content on it is black.
    static let accent = Color.white
    static let onAccent = Color.black
    /// Light grey for the second stop of accent gradients.
    static let accentSoft = Color(white: 0.82)
    static let text = Color.white
    static let text2 = Color.white.opacity(0.80)
    static let text3 = Color.white.opacity(0.62)

    /// Layered surfaces, darkest to lightest (#0B0B0B, #121212, #1C1C1C, #242424), pure neutral.
    static let layer1 = Color(white: 11 / 255)
    static let layer2 = Color(white: 18 / 255)
    static let card = Color(white: 28 / 255)
    static let cardHigh = Color(white: 36 / 255)
    static let placeholder = Color(white: 22 / 255)
    static let hairline = Color.white.opacity(0.12)
    static let hairlineStrong = Color.white.opacity(0.28)
    static let control = Color.white.opacity(0.14)

    /// Neutral greys for depth layers (Top 10 extrusion and similar).
    static let depth1 = Color(white: 0.30)
    static let depth2 = Color(white: 0.17)

    /// 8pt grid. Half step (4) only inside small controls.
    enum Space {
        static let half: CGFloat = 4
        static let s1: CGFloat = 8
        static let s2: CGFloat = 16
        static let s3: CGFloat = 24
        static let s4: CGFloat = 32
        static let s5: CGFloat = 40
    }

    static let pad: CGFloat = Space.s2
    static let rowGap: CGFloat = Space.s4
    /// Space between a section header and its content.
    static let headerGap: CGFloat = 12

    /// One radius scale, always continuous (Apple style): 8 small, 12 controls and posters, 16 cards, 24 sheets.
    enum Radius {
        static let small: CGFloat = 8
        static let poster: CGFloat = 12
        static let card: CGFloat = 16
        static let pill: CGFloat = 12
        static let sheet: CGFloat = 24
    }

    /// The radius of the phone's own screen corners (55 on recent iPhones), read once from the system; 0 on a
    /// square screen. Used where a shape meets the screen edge, so its corners follow the glass.
    @MainActor static let screenCorner: CGFloat = {
        let v = UIScreen.main.value(forKey: "_displayCornerRadius") as? CGFloat ?? 0
        return v.isFinite && v > 0 ? v : 0
    }()

    /// Top corners of a card sheet: in step with the screen's own curve (a little tighter, as the sheet sits just
    /// under the status bar), never smaller than the sheet radius.
    @MainActor static var sheetTopRadius: CGFloat {
        screenCorner > 0 ? min(48, max(Radius.sheet, screenCorner - 14)) : Radius.sheet
    }
}

/// Type scale: titles 26-32 bold, section 18 bold, body 15, secondary 13, caption 12. Never under 11.
enum Typo {
    static func largeTitle() -> Font { .system(size: 30, weight: .bold) }
    static func title() -> Font { .system(size: 26, weight: .bold) }
    static func section() -> Font { .system(size: 18, weight: .bold) }
    static func rowTitle() -> Font { .system(size: 15, weight: .semibold) }
    static func body() -> Font { .system(size: 15, weight: .regular) }
    static func secondary() -> Font { .system(size: 13, weight: .medium) }
    static func caption() -> Font { .system(size: 12, weight: .semibold) }
    static func button() -> Font { .system(size: 16, weight: .semibold) }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

extension View {
    /// Fine border + soft shadow: depth without blur.
    func cardDepth(_ radius: CGFloat) -> some View {
        self
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: 12, x: 0, y: 10)
    }

    /// Names a screen or section for UI tests without hiding the identifiers of what is inside it.
    func screenID(_ id: String) -> some View {
        accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }

    /// Lays out text in its own direction (English story inside the Arabic UI reads left-to-right).
    func textDirection(_ language: String) -> some View {
        let rtl = ["ar", "fa", "he", "ur"].contains(language)
        return self
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .multilineTextAlignment(.leading)
    }
}
