import SwiftUI

/// Mix design language (design/styles/mix/STYLE.md + tokens.css, 2026-12-12): black and white base, the brand red
/// #C8183F (pressed edge #B00828) only for small accents (selected tab lens, progress bars, tab underlines,
/// on-switches, download ring); every other colour comes from posters and photos. One type scale, one 4 pt spacing
/// scale, one radius hierarchy (content small, containers medium, controls capsule), one glass material.
///
/// Earlier notes - Design tokens (DESIGN.md, 2026-12-01): BLACK AND WHITE ONLY. True black base, layered neutral greys for
/// depth, white text and white accents. No hue anywhere in the interface; only posters, photos and trailers
/// keep their own colors.
enum Theme {
    /// QBB2-26 (OLED): the page is pure black #000000 (pixels off on OLED); QBB2-19 had a #0A0A0C charcoal.
    static let bg = Color.black
    /// QBB2-26 (OLED): raised surfaces - cards, empty tiles, panels - near-black #0E0E10 with a hairline edge
    /// (`oledSurface`), never a grey block (QBB2-19 had #1D1D1D).
    static let raised = Color(red: 14 / 255, green: 14 / 255, blue: 16 / 255)
    /// The accent is white (selected states, indicators, rings); content on it is black.
    static let accent = Color.white
    static let onAccent = Color.black
    /// Light grey for the second stop of accent gradients.
    static let accentSoft = Color(white: 0.82)
    static let text = Color.white
    /// QBB2-17 (TryBox look): the one brand red - the selected tab pill, progress bars, tab underlines and the
    /// add / setup pill buttons. Everything else stays black, greys and white.
    /// QBB2-19 (TryBox, sampled): a saturated crimson #C8183F, always solid (never faded with opacity).
    static let red = Color(red: 200 / 255, green: 24 / 255, blue: 63 / 255)
    /// The darker edge of the red (#B00828), for a pressed or bottom edge.
    static let redDeep = Color(red: 176 / 255, green: 8 / 255, blue: 40 / 255)
    /// QBB2-19 (TryBox): the solid dark grey of secondary buttons and unselected chips / segments (#2C2D2F),
    /// white text on it, no opacity.
    /// QBB2-26 (OLED): one step above the cards (#1A1A1D) so a secondary control still reads on pure black.
    static let control2 = Color(red: 26 / 255, green: 26 / 255, blue: 29 / 255)
    /// Mix: the fill of the ⋯ button in a continue card's notch (#1C1C1E).
    static let control2Notch = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// A dark red wash behind red icons and the sign-out style buttons.
    /// QBB2-19: solid (the red mixed into the page colour), not a see-through red.
    static let redWash = Color(red: 36 / 255, green: 8 / 255, blue: 16 / 255)
    /// QBB2-26 text hierarchy on OLED black. Audit 12: the third level was 45 % (4.4:1 on black, under WCAG AA for
    /// small text); it is 55 % now (6.3:1 on black, 6.0:1 on `control2`). The second level is 72 % (10.6:1).
    static let text2 = Color.white.opacity(0.72)
    static let text3 = Color.white.opacity(0.55)

    /// Layered surfaces, the website's values (styles.css): --surface #121212, --surface-2 #1C1C1E, the window
    /// surface #141416 (--lg-surface), and #121212 behind every picture frame (.frame).
    /// QBB2-19: sheets and windows use the page colour (TryBox); glass controls go on top.
    static let layer1 = bg
    static let layer2 = raised
    static let card = raised
    static let cardHigh = raised
    /// QBB2-26: picture placeholders one step lighter than the cards (#141416) so a loading poster still shows its box.
    static let placeholder = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)

    /// Every grey the website uses (qbb2-web src/styles.css and Glisse), by where it is used there.
    enum Site {
        static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
            Color(red: r / 255, green: g / 255, blue: b / 255).opacity(a)
        }
        /// --surface: frames, rows, segmented wells.
        static let surface = rgb(14, 14, 16)
        /// --surface-2: platform tiles, raised chips.
        static let surface2 = rgb(14, 14, 16)
        /// --lg-surface: windows (trailer, settings), menus, sheets. QBB2-26: pure black (OLED).
        static let window = rgb(0, 0, 0)
        static let windowAlpha = 0.94
        /// Mix `--glass` (rgb 34 34 36 / 0.56): chips, round buttons, secondary buttons, pills.
        static let glass = rgb(34, 34, 36, 0.56)
        /// Mix `--glass-strong` (rgb 20 20 22 / 0.78): the tab bar, menus, the player bar and side panels.
        static let glassStrong = rgb(20, 20, 22, 0.78)
        /// Sources page: panels #121214, the link field #1F1F22.
        static let panel = rgb(14, 14, 16)
        static let field = rgb(24, 24, 27)
        /// The paste button inside the link field (one step lighter than the field).
        static let pasteFill = rgb(44, 44, 46)
        /// Player: round controls and pills rgb(38 38 40 / 0.72), pressed rgb(80 80 82 / 0.85), lists
        /// rgb(30 30 32 / 0.9), the sources side panel rgb(24 24 26 / 0.94).
        static let playerControl = rgb(255, 255, 255, 0.07)
        static let playerPressed = rgb(80, 80, 82, 0.85)
        static let playerList = rgb(30, 30, 32, 0.62)
        static let playerSide = rgb(24, 24, 26, 0.94)
        /// Rating ring track (white 16%).
        static let ringTrack = Color.white.opacity(0.16)
    }
    /// QBB2-18: lines are one real pixel wide (1/displayScale), never 0.5 pt (1.5 px on a 3x screen, which drew
    /// a soft, smeared edge); a little more opaque so a 1 px line still reads.
    static let hairline = Color.white.opacity(0.10)
    @MainActor static let hair: CGFloat = 1 / max(1, UIScreen.main.scale)
    static let hairlineStrong = Color.white.opacity(0.28)
    /// Mix `--hair2`: the stronger 1 px separator (white 18 %).
    static let hairline2 = Color.white.opacity(0.18)
    static let control = Color.white.opacity(0.14)

    /// Neutral greys for depth layers (Top 10 extrusion and similar).
    static let depth1 = Color(white: 0.30)
    static let depth2 = Color(white: 0.17)

    /// Mix spacing: a 4 pt grid - 4 · 8 · 12 · 16 · 20 · 24 · 28 · 32 · 40.
    enum Space {
        static let half: CGFloat = 4
        static let s1: CGFloat = 8
        static let s1h: CGFloat = 12
        static let s2: CGFloat = 16
        static let s2h: CGFloat = 20
        static let s3: CGFloat = 24
        static let s3h: CGFloat = 28
        static let s4: CGFloat = 32
        static let s5: CGFloat = 40
    }

    /// Mix: the page margin is 20 pt on every screen (QBB2-26 had 16).
    static let pad: CGFloat = Space.s2h
    /// Mix: 28 pt between shelves (QBB2-26 had 24).
    static let rowGap: CGFloat = Space.s3h
    static let sectionGap: CGFloat = Space.s3h
    /// QBB2-26 (compact): 10 pt between posters in every sideways row (was 12).
    static let posterGap: CGFloat = 10
    /// QBB2-26 (compact): round / square header buttons are 32 pt (44 pt tap area kept).
    static let headerIcon: CGFloat = 32
    /// QBB2-26 (compact): action pills (Play, List, Download, chips) are 36 pt high.
    static let pillHeight: CGFloat = 36
    /// Mix: 12 pt between a shelf header and its row.
    static let headerGap: CGFloat = 12
    /// Mix: list rows are at least 52 pt high.
    static let listRowMin: CGFloat = 52
    /// Mix: primary / secondary capsule buttons are 48 pt high (44 the small one); chips 36.
    static let buttonHeight: CGFloat = 48
    static let buttonHeightSmall: CGFloat = 44

    /// Mix radius hierarchy, always continuous: xs 6 badges · s 10 posters, thumbs, tiles · m 14 wide cards, stills,
    /// fields · l 22 grouped lists, menus, player bar, side panels · xl 34 sheets · capsule for every control.
    enum Radius {
        static let xs: CGFloat = 6
        static let s: CGFloat = 10
        static let m: CGFloat = 14
        static let l: CGFloat = 22
        static let xl: CGFloat = 34
        /// Older names, mapped onto the Mix scale.
        static let small: CGFloat = xs
        static let poster: CGFloat = s
        static let card: CGFloat = m
        static let pill: CGFloat = s
        static let group: CGFloat = l
        static let sheet: CGFloat = xl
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

/// Mix type scale (system font, SF Arabic automatic): display 34/800 · title 28/700 · title2 22/700 · head 20/700
/// (shelves; 17 in-page sections) · row 15/600 · body 15/400 · sub 13/500 · cap 12/500 · label 11/600. Never under 11.
enum Typo {
    static func largeTitle() -> Font { .system(size: 34, weight: .heavy) }
    static func title() -> Font { .system(size: 28, weight: .bold) }
    static func title2() -> Font { .system(size: 22, weight: .bold) }
    static func section() -> Font { .system(size: 20, weight: .bold) }
    static func inPageSection() -> Font { .system(size: 17, weight: .bold) }
    static func label() -> Font { .system(size: 11, weight: .semibold) }
    static func rowTitle() -> Font { .system(size: 15, weight: .semibold) }
    static func body() -> Font { .system(size: 15, weight: .regular) }
    static func secondary() -> Font { .system(size: 13, weight: .medium) }
    static func caption() -> Font { .system(size: 12, weight: .semibold) }
    static func button() -> Font { .system(size: 16, weight: .semibold) }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

/// QBB2-15: reading text (stories, biographies, descriptions, list sub-lines, Settings notes) follows the phone's
/// text size. At the default size it is exactly the fixed size it was; larger sizes grow it, up to the app's cap
/// (`.dynamicTypeSize(...DynamicTypeSize.xxLarge)` on the root). Buttons, chips, the tab bar and the player keep
/// their fixed sizes (their heights are fixed).
struct ReadingFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

extension View {
    /// QBB2-15: a fixed-size font that grows with the phone's text size (reading text only; see ReadingFont).
    func readingFont(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ReadingFont(size: size, weight: weight, relativeTo: style))
    }

    /// Fine border + soft shadow: depth without blur.
    func cardDepth(_ radius: CGFloat) -> some View {
        self
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 6)
    }

    /// QBB2-26 (OLED): a near-black card (#0E0E10) with a one-pixel hairline edge instead of a grey block.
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

/// QBB2-19: Apple-style frosted glass on buttons, chips, segments and pills - the system's ultra-thin material
/// (no dark tint), a faint light sheen at the top and a one-pixel light rim. Icons and text on it stay full white.
struct SiteGlass<S: InsettableShape>: View {
    let shape: S
    var dim = false

    var body: some View {
        if #available(iOS 26.0, *) {
            // iOS 26: the system's Liquid Glass.
            Color.clear
                .glassEffect(.regular, in: shape)
                .opacity(dim ? 0.6 : 1)
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .environment(\.colorScheme, .dark)
            .opacity(dim ? 0.6 : 1)
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.12)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: Theme.hair))
        }
    }
}

extension View {
    /// Site glass behind a control, in a continuous rounded rectangle.
    func siteGlass(_ radius: CGFloat, dim: Bool = false) -> some View {
        background(SiteGlass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), dim: dim))
    }
}
