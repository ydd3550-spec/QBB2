import SwiftUI

// Reusable pieces of the redesign (stage 1): glass buttons and pills, the accent marker of a section, and quality
// badges. Every colour comes from the tokens (Theme), every font from the type roles, and every glass surface goes
// through `themedGlass`, so the accent, the font choice and the glass switch reach all of them live.

// MARK: - Glass button

/// A floating control on Liquid Glass: an icon alone (a circle) or an icon and a title (a capsule). `prominent`
/// fills it with the accent instead (the one primary action of a place). The tap area is never under 44 pt.
struct GlassButton: View {
    var icon: String? = nil
    var title: String? = nil
    /// The drawn height (the circle's size when there is no title).
    var size: CGFloat = Theme.headerIcon
    var style: GlassStyle = .chrome
    var prominent = false
    /// Stretches to the width it is offered (side-by-side hero buttons).
    var fill = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            face
                .frame(minWidth: Theme.tapMin, minHeight: Theme.tapMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressStyle(glass: !prominent))
    }

    private var iconSize: CGFloat { title == nil ? (size * 0.4).rounded() : 15 }

    @ViewBuilder
    private var face: some View {
        let label = HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: iconSize, weight: .bold))
                    .meltsOnPress()
            }
            if let title {
                Text(title)
                    .font(Typo.button())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(prominent ? Theme.onAccent : Color.white)
        .padding(.horizontal, title == nil ? 0 : Theme.Space.s2h)
        .frame(width: title == nil ? size : nil, height: size)
        .frame(maxWidth: fill ? .infinity : nil)
        if prominent {
            label.background(Theme.accent, in: Capsule())
        } else {
            label.themedGlass(style, in: Capsule(), interactive: true)
        }
    }
}

// MARK: - Glass pill

/// A small label pill (a kind, a date, "on air now"). `onArt` puts it on glass for use over a picture; otherwise it
/// is a solid near-black chip (cheap enough for every card of a scrolling row). `accent` fills it with the accent.
struct GlassPill: View {
    let text: String
    var icon: String? = nil
    var onArt = false
    var accent = false
    /// Latin labels (SERIES, 4K) read better in tracked capitals.
    var uppercase = false

    var body: some View {
        let label = HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
            }
            Text(uppercase ? text.uppercased() : text)
                .typeStyle(uppercase ? .eyebrow : .caption)
                .lineLimit(1)
        }
        .foregroundStyle(accent ? Theme.onAccent : Color.white)
        .padding(.horizontal, Theme.Space.s1 + 1)
        .frame(height: 24)
        if accent {
            label.background(Theme.accent, in: Capsule())
        } else if onArt {
            label.themedGlass(.badge, in: Capsule())
        } else {
            label
                .background(Color.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: Theme.hair))
        }
    }
}

// MARK: - Section marker

/// The accent mark in front of a section title (a short rounded bar in the accent colour).
struct AccentMark: View {
    var body: some View {
        Capsule()
            .fill(Theme.accent)
            .frame(width: 4, height: 18)
            .accessibilityHidden(true)
    }
}

// MARK: - Quality badges

/// One quality badge (4K, HDR, DV, ATMOS): tracked capitals in a thin outline, as on Apple TV. Latin, left to right.
struct QualityBadge: View {
    let label: String

    var body: some View {
        Text(verbatim: label)
            .font(Typo.badge())
            .tracking(0.4)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 5)
            .frame(height: 17)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.text2, lineWidth: 1))
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize()
    }
}

/// The quality badges a title or a source really has. Each flag must come from data the app already holds (a
/// source's resolution, the playing track's HDR / Dolby Vision / Atmos detection): nothing is guessed, and with no
/// flag set the row draws nothing. Dolby Vision replaces HDR (DV implies HDR).
struct QualityBadges: View {
    var uhd = false
    var hdr = false
    var dolbyVision = false
    var atmos = false

    var isEmpty: Bool { !(uhd || hdr || dolbyVision || atmos) }

    var body: some View {
        if !isEmpty {
            HStack(spacing: 4) {
                if uhd { QualityBadge(label: "4K") }
                if dolbyVision {
                    QualityBadge(label: "DV")
                } else if hdr {
                    QualityBadge(label: "HDR")
                }
                if atmos { QualityBadge(label: "ATMOS") }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Image frame

/// The one way pictures are framed: a continuous rounded clip of a token radius and a one-pixel hairline, over the
/// placeholder colour (RemoteImage draws the dark shimmer and the cross-fade).
extension View {
    func imageFrame(width: CGFloat, height: CGFloat, radius: CGFloat) -> some View {
        frame(width: width, height: height)
            .background(Theme.placeholder)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
    }
}
