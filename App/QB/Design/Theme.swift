import SwiftUI

/// Design tokens (DESIGN.md: black, white, red #E50914; no green, no blue).
enum Theme {
    static let bg = Color.black
    static let red = Color(red: 229 / 255, green: 9 / 255, blue: 20 / 255)
    static let text = Color.white
    static let text2 = Color.white.opacity(0.80)
    static let text3 = Color.white.opacity(0.62)
    /// Raised surfaces (#1C1C1E, #242426)
    static let card = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let cardHigh = Color(red: 36 / 255, green: 36 / 255, blue: 38 / 255)
    static let placeholder = Color(red: 22 / 255, green: 22 / 255, blue: 24 / 255)
    static let hairline = Color.white.opacity(0.12)
    static let hairlineStrong = Color.white.opacity(0.28)
    static let control = Color.white.opacity(0.14)

    static let pad: CGFloat = 16
    static let rowGap: CGFloat = 30

    enum Radius {
        static let poster: CGFloat = 10
        static let card: CGFloat = 14
        static let pill: CGFloat = 13
        static let sheet: CGFloat = 26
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
}

extension View {
    /// Fine border + soft shadow: depth without blur.
    func cardDepth(_ radius: CGFloat) -> some View {
        self
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: 12, x: 0, y: 10)   // ScreenBench dark shadow 0 14 32 -16 .6
    }

    /// Lays out text in its own direction (English story inside the Arabic UI reads left-to-right).
    func textDirection(_ language: String) -> some View {
        let rtl = ["ar", "fa", "he", "ur"].contains(language)
        return self
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .multilineTextAlignment(.leading)
    }
}
