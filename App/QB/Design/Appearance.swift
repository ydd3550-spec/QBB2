import SwiftUI
import Observation

// MARK: - The user's appearance choices (accent colour, glass on/off) and the device's Low Power state

/// UserDefaults keys of the appearance choices (read with @AppStorage in Settings).
enum AppearanceKeys {
    static let accent = "appearance.accent"
    static let reduceGlass = "appearance.reduceGlass"
    static let font = "appearance.font"
}

/// The typeface choice: the bundled IBM Plex Sans Arabic (default) or the system font (SF / SF Arabic).
enum FontChoice: String, CaseIterable, Identifiable, Sendable {
    case bundled, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bundled: return L("خط mov")
        case .system: return L("خط النظام")
        }
    }
}

/// The accent colours the user can pick. White is the default (the Apple TV look); every other colour tints the
/// primary button, selected chips and segments, progress bars, rings, lines and the tab bar.
enum AccentChoice: String, CaseIterable, Identifiable, Sendable {
    case white, red, gold, blue, purple, green

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .white: return .white
        case .red: return Color(red: 200 / 255, green: 24 / 255, blue: 63 / 255)      // #C8183F
        case .gold: return Color(red: 229 / 255, green: 160 / 255, blue: 13 / 255)    // #E5A00D
        case .blue: return Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)    // #0A84FF
        case .purple: return Color(red: 142 / 255, green: 108 / 255, blue: 255 / 255) // #8E6CFF
        case .green: return Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)    // #30D158
        }
    }

    /// Text and icons on the accent: black on the light colours, white on the darker ones.
    var onColor: Color {
        switch self {
        case .white, .gold, .green: return .black
        case .red, .blue, .purple: return .white
        }
    }

    var title: String {
        switch self {
        case .white: return L("أبيض")
        case .red: return L("أحمر")
        case .gold: return L("ذهبي")
        case .blue: return L("أزرق")
        case .purple: return L("بنفسجي")
        case .green: return L("أخضر")
        }
    }
}

/// The live appearance state. Observable: any view body that reads `Theme.accent`, `Theme.glassOn` or
/// `Motion.heavyAllowed` redraws by itself when the choice (or Low Power) changes - no environment plumbing needed
/// at each use. The stored choices are mirrored from @AppStorage by `AppAppearance` (the single writer is
/// UserDefaults); Low Power comes from the system notification.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()

    private(set) var accent: AccentChoice
    private(set) var reduceGlass: Bool
    private(set) var font: FontChoice
    private(set) var lowPower: Bool

    @ObservationIgnored private var powerObserver: NSObjectProtocol?

    private init() {
        let d = UserDefaults.standard
        accent = AccentChoice(rawValue: d.string(forKey: AppearanceKeys.accent) ?? "") ?? .white
        reduceGlass = d.bool(forKey: AppearanceKeys.reduceGlass)
        font = FontChoice(rawValue: d.string(forKey: AppearanceKeys.font) ?? "") ?? .bundled
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                                               queue: .main) { [weak self] _ in
            let on = ProcessInfo.processInfo.isLowPowerModeEnabled
            guard let self, self.lowPower != on else { return }
            self.lowPower = on
        }
    }

    /// Takes the stored choices (called from the main thread by `AppAppearance`). Only real changes are written, so
    /// nothing redraws for nothing.
    func apply(accentRaw: String, reduceGlass glassOff: Bool, fontRaw: String) {
        let a = AccentChoice(rawValue: accentRaw) ?? .white
        if a != accent { accent = a }
        if glassOff != reduceGlass { reduceGlass = glassOff }
        let f = FontChoice(rawValue: fontRaw) ?? .bundled
        if f != font { font = f }
    }
}

// MARK: - Environment

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = .white
}

private struct GlassEnabledKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

extension EnvironmentValues {
    /// The user's accent colour (the same value as `Theme.accent`), for views that prefer the environment.
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }

    /// False when the user turned glass off (the same value as `Theme.glassOn`).
    var glassEnabled: Bool {
        get { self[GlassEnabledKey.self] }
        set { self[GlassEnabledKey.self] = newValue }
    }
}

/// Put once on each root (the app and every full-screen cover that sets its own environment): mirrors the stored
/// appearance choices into `ThemeStore`, tints the system controls (tab bar, toggles, links) with the accent, and
/// hands the accent and the glass switch down the environment.
struct AppAppearance: ViewModifier {
    @AppStorage(AppearanceKeys.accent) private var accentRaw: String = AccentChoice.white.rawValue
    @AppStorage(AppearanceKeys.reduceGlass) private var reduceGlass: Bool = false
    @AppStorage(AppearanceKeys.font) private var fontRaw: String = FontChoice.bundled.rawValue

    func body(content: Content) -> some View {
        let accent: AccentChoice = AccentChoice(rawValue: accentRaw) ?? .white
        content
            // Text with no font of its own reads in the system body style (17, Dynamic Type) of the chosen face.
            .font(AppFont.defaultBody)
            .tint(accent.color)
            .environment(\.appAccent, accent.color)
            .environment(\.glassEnabled, !reduceGlass)
            .onAppear { sync() }
            .onChange(of: accentRaw) { _, _ in sync() }
            .onChange(of: reduceGlass) { _, _ in sync() }
            .onChange(of: fontRaw) { _, _ in sync() }
    }

    private func sync() {
        ThemeStore.shared.apply(accentRaw: accentRaw, reduceGlass: reduceGlass, fontRaw: fontRaw)
    }
}

extension View {
    /// The app's appearance (accent tint, glass switch); see `AppAppearance`.
    func appAppearance() -> some View { modifier(AppAppearance()) }
}

// MARK: - Glass styles

/// The named glass styles. Liquid Glass goes on floating chrome only - the header buttons, the tab bar (system),
/// controls laid over pictures, the player's controls and panels - never on content cards.
enum GlassStyle {
    /// Header buttons and floating chrome (the profile button, back buttons, the categories chip).
    case chrome
    /// Controls over a picture (hero "more info", mute, card overlay pills): a hint of dark tint so white reads.
    case overArt
    /// Player controls and panels: darker, so the film never washes the labels out.
    case player
    /// Small badges and chips laid on cards.
    case badge

    @available(iOS 26.0, *)
    func glass(interactive: Bool) -> Glass {
        var g: Glass
        switch self {
        case .chrome: g = Glass.regular
        case .overArt: g = Glass.regular.tint(Color.black.opacity(0.22))
        case .player: g = Glass.regular.tint(Color.black.opacity(0.32))
        case .badge: g = Glass.clear.tint(Color.black.opacity(0.28))
        }
        if interactive { g = g.interactive() }
        return g
    }

    /// The solid stand-in when glass is off.
    var solid: Color {
        switch self {
        case .chrome, .badge: return Theme.glassSolid
        case .overArt: return Color.black.opacity(0.62)
        case .player: return Theme.glassSolidStrong.opacity(0.92)
        }
    }
}

/// Glass of a named style in `shape`, or its solid stand-in (with a one-pixel rim) when glass is off.
struct ThemedGlass<S: InsettableShape>: ViewModifier {
    let style: GlassStyle
    let shape: S
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if Theme.glassOn {
            content.glassEffect(style.glass(interactive: interactive), in: shape)
        } else {
            content
                .background(shape.fill(style.solid))
                .overlay(shape.strokeBorder(Theme.hairline2, lineWidth: Theme.hair).allowsHitTesting(false))
        }
    }
}

extension View {
    /// Liquid Glass of a named style behind this view (solid when glass is off).
    func themedGlass<S: InsettableShape>(_ style: GlassStyle, in shape: S, interactive: Bool = false) -> some View {
        modifier(ThemedGlass(style: style, shape: shape, interactive: interactive))
    }
}
