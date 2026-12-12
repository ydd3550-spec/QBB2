import SwiftUI

/// mov design system (2026-12, "Glass" redesign, stage 1). One token set for the whole app:
///
/// - **Colour**: a pure black page (OLED), near-black raised surfaces, white text in three levels, and ONE accent
///   colour the user picks (white by default; red, gold, blue, purple or green). Every accent use reads
///   `Theme.accent` / `Theme.onAccent`, which follow the choice live (see `ThemeStore`, Appearance.swift). The brand
///   red stays as a fixed colour for errors, destructive actions and "live" marks only.
/// - **Type**: one scale of roles (`TypeRole`, display 34 → badge 10) in the bundled IBM Plex Sans Arabic or the
///   system font, the user's choice (`AppFont`); `Typo` keeps the older call sites.
/// - **Spacing**: a 4 pt grid (`Theme.Space`), 20 pt page margins, 28 pt between shelves.
/// - **Radii**: continuous corners, content small (posters 10), containers medium (cards 14, groups 22), controls
///   capsule (`Theme.Radius`).
/// - **Shadows**: three named depths (`Theme.Shadow`), used sparingly (never per cell in a scrolling row).
/// - **Glass**: iOS 26 Liquid Glass on floating chrome (nav, tab bar, profile button, controls over pictures,
///   player controls) in a few named styles (`GlassStyle`, Appearance.swift). One switch ("تقليل الزجاج") swaps
///   every glass surface for a solid one.
/// - **Motion**: springs and curves in `Motion` (Motion.swift); heavy animations stop with Reduce Motion or Low Power.
enum Theme {
    // MARK: Colour - page and surfaces

    /// The page: pure black #000000 (pixels off on OLED).
    static let bg = Color.black
    /// Raised surfaces (cards, empty tiles, panels): near-black #0E0E10 with a hairline edge (`oledSurface`).
    static let raised = Color(red: 14 / 255, green: 14 / 255, blue: 16 / 255)
    /// One step above `raised`: secondary controls and unselected segments (#1A1A1D).
    static let control2 = Color(red: 26 / 255, green: 26 / 255, blue: 29 / 255)
    /// The ⋯ button in a continue card's notch (#1C1C1E).
    static let control2Notch = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// Picture placeholders one step lighter than the cards (#141416), so a loading poster still shows its box.
    static let placeholder = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)
    /// The solid surface that stands in for glass when glass is turned off (#1C1C1F, with a hairline rim).
    static let glassSolid = Color(red: 28 / 255, green: 28 / 255, blue: 31 / 255)
    /// The same solid surface for large panels (sheets, menus, the player's side panel) (#141417).
    static let glassSolidStrong = Color(red: 20 / 255, green: 20 / 255, blue: 23 / 255)

    /// Older surface names, all on the same near-black.
    static let layer1 = bg
    static let layer2 = raised
    static let card = raised
    static let cardHigh = raised

    // MARK: Colour - text and lines

    static let text = Color.white
    /// Second text level, 72 % (10.6:1 on black).
    static let text2 = Color.white.opacity(0.72)
    /// Third text level, 55 % (6.3:1 on black; WCAG AA for small text).
    static let text3 = Color.white.opacity(0.55)

    /// Lines are one real pixel wide (1 / display scale).
    static let hairline = Color.white.opacity(0.10)
    /// The stronger 1 px separator (white 18 %).
    static let hairline2 = Color.white.opacity(0.18)
    static let hairlineStrong = Color.white.opacity(0.28)
    @MainActor static let hair: CGFloat = 1 / max(1, UIScreen.main.scale)
    /// A light fill for quiet controls (white 14 %).
    static let control = Color.white.opacity(0.14)

    /// Neutral greys for depth layers (Top 10 extrusion and similar).
    static let depth1 = Color(white: 0.30)
    static let depth2 = Color(white: 0.17)

    // MARK: Colour - accent (follows the user's choice live)

    /// The accent: selected states, the primary (Play) button, progress, rings and lines. White by default.
    /// Reading it inside a view body subscribes that view to the choice, so it redraws the moment it changes.
    static var accent: Color { ThemeStore.shared.accent.color }
    /// Text and icons on top of the accent (black on white and gold, white on the darker colours).
    static var onAccent: Color { ThemeStore.shared.accent.onColor }
    /// The accent a little softer (second stop of accent gradients, pressed edges).
    static var accentSoft: Color { accent.opacity(0.82) }
    /// The accent as a faint wash behind accent icons and selected rows.
    static var accentWash: Color { accent.opacity(0.16) }
    /// On-switches: the accent, or the brand red while the accent is white (a white switch reads as off).
    static var switchTint: Color { ThemeStore.shared.accent == .white ? red : accent }

    // MARK: Colour - brand red (fixed)

    /// The brand red #C8183F: errors, destructive actions and "live" marks. Also one of the accent choices.
    static let red = Color(red: 200 / 255, green: 24 / 255, blue: 63 / 255)
    /// Its darker edge (#B00828).
    static let redDeep = Color(red: 176 / 255, green: 8 / 255, blue: 40 / 255)
    /// A dark red wash (solid, the red mixed into the page colour).
    static let redWash = Color(red: 36 / 255, green: 8 / 255, blue: 16 / 255)

    // MARK: Glass

    /// False when the user turned glass off ("تقليل الزجاج"): every glass surface draws its solid stand-in.
    static var glassOn: Bool { !ThemeStore.shared.reduceGlass }

    /// Every grey the earlier website-based design used, by where it is used. Kept for the screens that still read
    /// them (Settings, Sources, the player); stage 2 folds them into `GlassStyle`.
    enum Site {
        static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
            Color(red: r / 255, green: g / 255, blue: b / 255).opacity(a)
        }
        static let surface = rgb(14, 14, 16)
        static let surface2 = rgb(14, 14, 16)
        static let window = rgb(0, 0, 0)
        static let windowAlpha = 0.94
        static let glass = rgb(34, 34, 36, 0.56)
        static let glassStrong = rgb(20, 20, 22, 0.78)
        static let panel = rgb(14, 14, 16)
        static let field = rgb(24, 24, 27)
        static let pasteFill = rgb(44, 44, 46)
        static let playerControl = rgb(255, 255, 255, 0.07)
        static let playerPressed = rgb(80, 80, 82, 0.85)
        static let playerList = rgb(30, 30, 32, 0.62)
        static let playerSide = rgb(24, 24, 26, 0.94)
        static let ringTrack = Color.white.opacity(0.16)
    }

    // MARK: Spacing (4 pt grid)

    enum Space {
        /// 4 · 8 · 12 · 16 · 20 · 24 · 28 · 32 · 40 · 48 (older names).
        static let half: CGFloat = 4
        static let s1: CGFloat = 8
        static let s1h: CGFloat = 12
        static let s2: CGFloat = 16
        static let s2h: CGFloat = 20
        static let s3: CGFloat = 24
        static let s3h: CGFloat = 28
        static let s4: CGFloat = 32
        static let s5: CGFloat = 40
        static let s6: CGFloat = 48
        /// The same grid by size name.
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    /// The page margin, 20 pt on every screen.
    static let pad: CGFloat = Space.s2h
    /// 28 pt between shelves.
    static let rowGap: CGFloat = Space.s3h
    static let sectionGap: CGFloat = Space.s3h
    /// 10 pt between posters in every sideways row.
    static let posterGap: CGFloat = 10
    /// 12 pt between a shelf header and its row.
    static let headerGap: CGFloat = Space.s1h

    // MARK: Sizes

    /// Header circles draw 36 pt inside a 44 pt tap area.
    static let headerIcon: CGFloat = 36
    /// Chips and action pills are 36 pt high.
    static let pillHeight: CGFloat = 36
    /// List rows are at least 52 pt high.
    static let listRowMin: CGFloat = 52
    /// Primary / secondary capsule buttons are 48 pt high (44 the small one).
    static let buttonHeight: CGFloat = 48
    static let buttonHeightSmall: CGFloat = 44
    /// The smallest tap area anywhere.
    static let tapMin: CGFloat = 44

    // MARK: Radii (always continuous)

    /// xs 6 badges · s 10 posters, thumbs, tiles · m 14 wide cards, stills, fields · l 22 grouped lists, menus,
    /// player bar, side panels · xl 34 sheets · capsule for every control.
    enum Radius {
        static let xs: CGFloat = 6
        static let s: CGFloat = 10
        static let m: CGFloat = 14
        static let l: CGFloat = 22
        static let xl: CGFloat = 34
        /// Role names.
        static let badge: CGFloat = xs
        static let small: CGFloat = xs
        static let poster: CGFloat = s
        static let card: CGFloat = m
        static let pill: CGFloat = s
        static let group: CGFloat = l
        static let sheet: CGFloat = xl
    }

    // MARK: Shadows

    /// The three depths. A shadow costs an offscreen pass, so they go on single floating things (a logo over a
    /// picture, a lifted card, a menu), never on every card of a scrolling row.
    struct Shadow {
        let color: Color
        let radius: CGFloat
        let y: CGFloat

        /// A title logo or a title over a picture: a soft dark halo so it reads on any art.
        static let logo = Shadow(color: .black.opacity(0.5), radius: 12, y: 2)
        /// A card lifted off the page (a peek, a featured card).
        static let lift = Shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        /// Text over a picture.
        static let text = Shadow(color: .black.opacity(0.5), radius: 4, y: 1)
    }

    // MARK: Screen corners

    /// The radius of the phone's own screen corners (55 on recent iPhones), read once from the system; 0 on a
    /// square screen. Used where a shape meets the screen edge, so its corners follow the glass.
    @MainActor static let screenCorner: CGFloat = {
        let v = UIScreen.main.value(forKey: "_displayCornerRadius") as? CGFloat ?? 0
        return v.isFinite && v > 0 ? v : 0
    }()

    /// Top corners of a card sheet: in step with the screen's own curve (a little tighter), never smaller than the
    /// sheet radius.
    @MainActor static var sheetTopRadius: CGFloat {
        screenCorner > 0 ? min(48, max(Radius.sheet, screenCorner - 14)) : Radius.sheet
    }
}

// MARK: - Typography

/// The app's typeface. Bundled: IBM Plex Sans Arabic (SIL OFL 1.1, Arabic + Latin, Resources/Fonts, registered by
/// UIAppFonts) - the default. System: SF / SF Arabic. When the bundled files are missing the system font is used.
/// Plex has four weights here (Regular, Medium, SemiBold, Bold); lighter weights draw Regular, heavier ones Bold.
/// Monospaced and rounded designs always use the system font (times, counters, the rating number).
enum AppFont {
    static let family = "IBMPlexSansArabic"

    /// The bundled files are registered (checked once).
    static let bundledAvailable: Bool = UIFont(name: "IBMPlexSansArabic-Regular", size: 12) != nil

    /// True when text draws in the bundled face. Read inside a view body, it subscribes the view to the choice.
    static var usesBundled: Bool { ThemeStore.shared.font == .bundled && bundledAvailable }

    static func postScriptName(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light, .regular: return family + "-Regular"
        case .medium: return family + "-Medium"
        case .semibold: return family + "-SemiBold"
        default: return family + "-Bold"
        }
    }

    /// A fixed-size font in the chosen face.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        if design == .default && usesBundled {
            return .custom(postScriptName(weight), fixedSize: size)
        }
        return .system(size: size, weight: weight, design: design)
    }

    /// The default for text that sets no font of its own: the system body style (17, Dynamic Type), in the chosen face.
    static var defaultBody: Font {
        usesBundled ? .custom(postScriptName(.regular), size: 17, relativeTo: .body) : .body
    }

    /// The UIKit font of the same choice (for text drawn outside SwiftUI).
    static func uiFont(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        if usesBundled {
            let w: Font.Weight
            switch weight {
            case .medium: w = .medium
            case .semibold: w = .semibold
            case .bold, .heavy, .black: w = .bold
            default: w = .regular
            }
            if let f = UIFont(name: postScriptName(w), size: size) { return f }
        }
        return UIFont.systemFont(ofSize: size, weight: weight)
    }
}

/// The full type scale. Each role has a size, a weight, tracking (applied to Latin text only: letter-spacing pulls
/// Arabic letters apart) and extra line spacing for multi-line text.
///
/// display 34/bold · title 28/bold · title2 22/bold · headline (shelves) 20/bold · subheadline (in-page sections)
/// 17/bold · body 15/regular · callout (card titles) 15/semibold · button 16/semibold · pill 14/semibold ·
/// footnote 13/medium · caption 12/semibold · label 11/semibold · eyebrow 11/bold · badge 10/bold. Never under 10.
enum TypeRole: Sendable {
    case display, title, title2, headline, subheadline, body, callout, button, pill, footnote, caption, label, eyebrow, badge

    var size: CGFloat {
        switch self {
        case .display: return 34
        case .title: return 28
        case .title2: return 22
        case .headline: return 20
        case .subheadline: return 17
        case .body, .callout: return 15
        case .button: return 16
        case .pill: return 14
        case .footnote: return 13
        case .caption: return 12
        case .label, .eyebrow: return 11
        case .badge: return 10
        }
    }

    var weight: Font.Weight {
        switch self {
        case .display, .title, .title2, .headline, .subheadline, .eyebrow, .badge: return .bold
        case .callout, .button, .pill, .caption, .label: return .semibold
        case .footnote: return .medium
        case .body: return .regular
        }
    }

    /// Letter-spacing in points for Latin text (tight on big titles, open on small capitals).
    var tracking: CGFloat {
        switch self {
        case .display: return -0.6
        case .title: return -0.4
        case .title2, .headline: return -0.2
        case .eyebrow: return 1.2
        case .badge: return 0.4
        default: return 0
        }
    }

    /// Extra space between lines of multi-line text.
    var lineSpacing: CGFloat {
        switch self {
        case .body: return 4
        case .footnote, .caption: return 2
        case .display, .title, .title2: return 0
        default: return 1
        }
    }

    var font: Font { AppFont.font(size, weight) }
}

extension View {
    /// Applies a type role: its font, its Latin tracking and its line spacing.
    func typeStyle(_ role: TypeRole) -> some View {
        font(role.font)
            .tracking(L10n.language == .arabic ? 0 : role.tracking)
            .lineSpacing(role.lineSpacing)
    }
}

/// The type scale as plain fonts (older call sites): each one follows the font choice live.
enum Typo {
    static func largeTitle() -> Font { TypeRole.display.font }
    static func display() -> Font { TypeRole.display.font }
    /// A title drawn as text over a hero picture when it has no logo.
    static func heroTitle() -> Font { AppFont.font(32, .bold) }
    static func title() -> Font { TypeRole.title.font }
    static func title2() -> Font { TypeRole.title2.font }
    static func section() -> Font { TypeRole.headline.font }
    static func headline() -> Font { TypeRole.headline.font }
    static func inPageSection() -> Font { TypeRole.subheadline.font }
    static func rowTitle() -> Font { TypeRole.callout.font }
    static func body() -> Font { TypeRole.body.font }
    static func button() -> Font { TypeRole.button.font }
    static func pill() -> Font { TypeRole.pill.font }
    static func secondary() -> Font { TypeRole.footnote.font }
    static func caption() -> Font { TypeRole.caption.font }
    static func label() -> Font { TypeRole.label.font }
    static func eyebrow() -> Font { TypeRole.eyebrow.font }
    /// Quality badges (4K, HDR, DV, Atmos).
    static func badge() -> Font { TypeRole.badge.font }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

/// Reading text (stories, biographies, descriptions, list sub-lines, Settings notes) follows the phone's text size.
/// At the default size it is exactly the fixed size it was; larger sizes grow it, up to the app's cap
/// (`.dynamicTypeSize(...DynamicTypeSize.xxLarge)` on the root). Buttons, chips, the tab bar and the player keep their
/// fixed sizes.
struct ReadingFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View { content.font(AppFont.font(size, weight)) }
}

extension View {
    /// A fixed-size font that grows with the phone's text size (reading text only; see ReadingFont).
    func readingFont(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ReadingFont(size: size, weight: weight, relativeTo: style))
    }

    /// One of the named shadows (`Theme.Shadow`).
    func themeShadow(_ s: Theme.Shadow) -> some View {
        shadow(color: s.color, radius: s.radius, x: 0, y: s.y)
    }

    /// Fine border + soft shadow: depth without blur. For single cards only, never every cell of a row.
    func cardDepth(_ radius: CGFloat) -> some View {
        self
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 6)
    }

    /// A near-black card (#0E0E10) with a one-pixel hairline edge instead of a grey block.
    func oledSurface(_ radius: CGFloat) -> some View {
        self
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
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

/// Glass behind a control: the system's Liquid Glass (non-interactive pane) in `shape`; with glass turned off, the
/// solid stand-in (#1C1C1F with a one-pixel light rim). Icons and text on it stay full white.
struct SiteGlass<S: InsettableShape>: View {
    let shape: S
    var dim = false

    var body: some View {
        if Theme.glassOn {
            Color.clear
                .glassEffect(.regular, in: shape)
                .opacity(dim ? 0.6 : 1)
        } else {
            shape.fill(Theme.glassSolid)
                .overlay(shape.strokeBorder(Theme.hairline2, lineWidth: Theme.hair))
                .opacity(dim ? 0.6 : 1)
        }
    }
}

extension View {
    /// Glass behind a control, in a continuous rounded rectangle.
    func siteGlass(_ radius: CGFloat, dim: Bool = false) -> some View {
        background(SiteGlass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), dim: dim))
    }
}
