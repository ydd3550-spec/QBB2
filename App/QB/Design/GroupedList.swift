import SwiftUI

// Redesign stage 2: the grouped-list pieces of the settings-like pages (Settings, add-ons and services, profiles) and
// the one empty-state look of the tab pages (Search, My Box, Downloads). Pear / Apple TV look: a group is a rounded
// glass card (radius l, solid when glass is off) that may open with an accent icon and a title; rows carry an accent
// icon on a soft tile, a title, an optional quiet line and their control at the end. Everything reads the tokens, so
// the accent, the font and the glass switch reach it live. Layout uses leading / trailing only (Arabic mirrors).

// MARK: - Icon tile

/// The accent icon at the start of a row: the symbol in the accent on a faint accent wash (Pear's tinted tiles).
/// `tint` overrides the accent (the brand red for a destructive row).
struct ListIcon: View {
    let icon: String
    var tint: Color? = nil
    var size: CGFloat = 30

    var body: some View {
        let c: Color = tint ?? Theme.accent
        Image(systemName: icon)
            .font(.system(size: (size * 0.47).rounded(), weight: .semibold))
            .foregroundStyle(c)
            .frame(width: size, height: size)
            .background(c.opacity(0.16), in: RoundedRectangle(cornerRadius: (size * 0.27).rounded(), style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Group

/// The surface of a group: glass of the chrome style in a radius-l card, or the solid stand-in when glass is off.
extension View {
    func groupSurface(_ radius: CGFloat = Theme.Radius.l) -> some View {
        themedGlass(.chrome, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// One group of rows. With a title it opens with the title (and an optional accent icon) inside the card, as Pear's
/// "Integrations" / "Library" cards; a footer line sits under the card in the third text level.
struct GlassGroup<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    HStack(spacing: 10) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                        }
                        Text(title)
                            .typeStyle(.subheadline)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.Space.s2)
                    .padding(.top, Theme.Space.s2)
                    .padding(.bottom, Theme.Space.xs)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .groupSurface()
            if let footer {
                Text(footer)
                    .typeStyle(.caption)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Space.s2)
            }
        }
    }
}

/// The hairline between two rows of a group, starting after the icon column (mirrors in Arabic).
struct ListDivider: View {
    /// Where the line starts from the leading edge (16 margin + 30 icon + 12 gap).
    var inset: CGFloat = 58

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: Theme.hair)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

// MARK: - Rows

/// A row: accent icon, title (and an optional quiet line under it), then its control at the end.
struct ListRow<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var iconTint: Color? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            ListIcon(icon: icon, tint: iconTint)
            VStack(alignment: .leading, spacing: 2) {
                // Never wider than the card (QBB2-11 item 2): long titles shrink a little, then end with "…".
                Text(title)
                    .readingFont(15, weight: .semibold, relativeTo: .body)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .readingFont(12, weight: .medium, relativeTo: .caption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: Theme.Space.s1)
            trailing()
        }
        .padding(.horizontal, Theme.Space.s2)
        .padding(.vertical, Theme.Space.xs)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 58)
    }
}

/// A row whose control is too wide for the end of the line (a segmented choice, swatches, a field): the icon and the
/// title on top, the control under them at full width, an optional quiet line under that.
struct StackedListRow<Control: View>: View {
    let icon: String
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1h) {
            HStack(spacing: Theme.Space.md) {
                ListIcon(icon: icon)
                Text(title)
                    .readingFont(15, weight: .semibold, relativeTo: .body)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            control()
            if let detail, !detail.isEmpty {
                Text(detail)
                    .readingFont(12, weight: .medium, relativeTo: .caption)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The end of a row that opens a page: an optional value in the second text level, then a chevron (mirrors in RTL).
struct ListDisclosure: View {
    var value: String? = nil

    var body: some View {
        HStack(spacing: Theme.Space.s1) {
            if let value, !value.isEmpty {
                Text(value)
                    .typeStyle(.footnote)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.forward")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.text3)
        }
    }
}

/// A small status word under a service name (Pear's green "Connected"): the accent when on, the third level when off.
struct StatusText: View {
    let text: String
    var on: Bool

    var body: some View {
        Text(text)
            .typeStyle(.caption)
            .foregroundStyle(on ? Theme.accent : Theme.text3)
            .lineLimit(1)
    }
}

// MARK: - Empty state

/// The one empty-state look of the tab pages: the icon in a glass circle with an accent rim, a title2 title, a quiet
/// line, and optionally one accent action. Callers keep their own accessibility identifier on it.
struct EmptyPanel: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var actionIcon: String? = nil
    var actionID: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Space.s1h) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 64, height: 64)
                .themedGlass(.chrome, in: Circle())
                .overlay(Circle().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1))
                .padding(.bottom, Theme.Space.xs)
                .accessibilityHidden(true)
            Text(title)
                .typeStyle(.title2)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .readingFont(14, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 6) {
                        if let actionIcon {
                            Image(systemName: actionIcon).font(.system(size: 13, weight: .bold))
                        }
                        Text(actionTitle).typeStyle(.button)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, Theme.Space.s2h)
                    .frame(height: Theme.buttonHeightSmall)
                    .background(Theme.accent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .padding(.top, Theme.Space.xs)
                .accessibilityIdentifier(actionID ?? "emptyPanel.action")
            }
        }
        .padding(.vertical, Theme.Space.s4)
        .padding(.horizontal, Theme.Space.s3)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Accent pill button

/// A compact capsule action ("إضافة", "احذف"): the accent with its own text colour, or the destructive brand red, or
/// a quiet glass capsule. Fixed size so the label can change inside it without moving anything.
struct PillButtonFace: View {
    enum Kind { case accent, destructive, quiet, dim }
    let kind: Kind
    var width: CGFloat? = nil
    var height: CGFloat = 32

    var body: some View {
        switch kind {
        case .accent: Capsule().fill(Theme.accent).frame(width: width, height: height)
        case .destructive: Capsule().fill(Theme.red).frame(width: width, height: height)
        case .quiet: Capsule().fill(Theme.control).frame(width: width, height: height)
        case .dim: Capsule().fill(Theme.accent.opacity(0.22)).frame(width: width, height: height)
        }
    }

    /// The colour of a label on this face.
    static func foreground(_ kind: Kind) -> Color {
        switch kind {
        case .accent: return Theme.onAccent
        case .destructive: return .white
        case .quiet, .dim: return Theme.text
        }
    }
}

// MARK: - Page glow

/// A soft accent glow at the top of a settings-like page (Pear's tinted backdrop), so the glass groups have colour to
/// bend. Drawn once behind the page, under everything; it never moves and takes no taps.
struct PageGlow: View {
    var body: some View {
        GeometryReader { g in
            RadialGradient(colors: [Theme.accent.opacity(0.20), Theme.accent.opacity(0.06), Color.clear],
                           center: UnitPoint(x: 0.5, y: -0.05),
                           startRadius: 0, endRadius: max(g.size.width, 1) * 0.95)
                .frame(height: min(g.size.height, 460))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
