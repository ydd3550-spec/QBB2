import SwiftUI

// Redesign stage 2 (player): one Liquid Glass look for every piece of the player's chrome and every panel that opens
// from one of its buttons. Controls wear `GlassStyle.player` (through `themedGlass`, so the reduce-glass switch turns
// them into the solid stand-in); panels wear a darker glass so their rows read over any picture. Selection is the
// accent colour (white by default), never brand red; red stays for errors only.

enum PlayerKit {
    /// The big panels (الصوت والترجمة, the sources side panel's rows) and the small lists (الإعدادات).
    static let panelRadius: CGFloat = 26
    static let listRadius: CGFloat = 22
    /// One row of a list (a track, a folder, a setting).
    static let rowHeight: CGFloat = 38
    static let rowRadius: CGFloat = 12
    /// One option of a small set (size, style, on / off).
    static let choiceHeight: CGFloat = 32
    static let choiceRadius: CGFloat = 10
    /// The resting fill of a row or an option on the panel's glass.
    static let rowFill = Color.white.opacity(0.07)
    /// A row that is on (the track playing, the folder holding it).
    static let rowFillOn = Color.white.opacity(0.17)
    /// The panel's dark tint over the film (glass on) and its solid stand-in (glass off).
    static let panelTint = Color.black.opacity(0.46)
    static let panelSolid = Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255).opacity(0.97)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { AppFont.font(size, weight) }
}

extension View {
    /// A player control (button, chip, pill, the control capsule) on the player's Liquid Glass.
    func playerGlass<S: InsettableShape>(_ shape: S, interactive: Bool = false) -> some View {
        themedGlass(.player, in: shape, interactive: interactive)
    }

    /// A player panel or list: darker glass with a fine light rim; the solid dark stand-in when glass is off.
    func playerPanelGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(PlayerPanelSurface(shape: shape))
    }

    /// A row's resting surface inside a panel (no glass on glass): a soft fill, a little brighter when on.
    func playerRowSurface(on: Bool, radius: CGFloat = PlayerKit.rowRadius) -> some View {
        background(on ? PlayerKit.rowFillOn : PlayerKit.rowFill,
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The panels' surface: system glass tinted dark (so white text reads over a bright scene), or a solid near-black
/// panel when glass is turned off. A one-pixel light rim on both.
struct PlayerPanelSurface<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if Theme.glassOn {
            content
                .glassEffect(Glass.regular.tint(PlayerKit.panelTint), in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: Theme.hair).allowsHitTesting(false))
        } else {
            content
                .background(shape.fill(PlayerKit.panelSolid))
                .overlay(shape.strokeBorder(Theme.hairline2, lineWidth: Theme.hair).allowsHitTesting(false))
                .compositingGroup()
        }
    }
}

/// The title of a section inside a player panel: a small icon and a quiet label (الصوت, الترجمة, المظهر …).
struct PlayerSectionTitle: View {
    let title: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.text3)
            }
            Text(title)
                .font(PlayerKit.font(12, .semibold))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
        }
        .frame(height: 18)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The selected mark of a row: an accent check.
struct PlayerCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Theme.accent)
            .accessibilityHidden(true)
    }
}

/// A small round header button inside a panel (close, back): a soft disc, no glass of its own on the panel's glass.
struct PlayerPanelIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.12), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(label)
    }
}
