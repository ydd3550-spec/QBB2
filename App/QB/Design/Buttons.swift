import SwiftUI

// Every button answers inside itself: no toast, no banner, no text popping up elsewhere.
// Touch-down: haptic + press. Release: the action runs at once while the button finishes its own animation.

// MARK: - Shapes

struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.18, y: r.minY + r.height * 0.54))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: r.minY + r.height * 0.76))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.84, y: r.minY + r.height * 0.28))
        return p
    }
}

struct PlusShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.16))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.84))
        p.move(to: CGPoint(x: r.minX + r.width * 0.16, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.84, y: r.midY))
        return p
    }
}

// MARK: - Sweep press (Play / primary): press-in, then a thin ring runs around the edge

struct SweepPressStyle: ButtonStyle {
    var radius: CGFloat = 10
    var color: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        SweepBody(configuration: configuration, radius: radius, color: color)
    }
}

private struct SweepBody: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let color: Color
    @State private var sweep: CGFloat = 0
    @State private var ring: Double = 0

    var body: some View {
        let reduce = Motion.reduceMotion
        configuration.label
            // QBB2-19: the label knows it is held (an icon marked meltsOnPress sinks into the button).
            .environment(\.qbPressed, configuration.isPressed)
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .inset(by: 1.25)
                    .trim(from: 0, to: reduce ? 1 : sweep)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .opacity(ring)
                    .allowsHitTesting(false)
            }
            // QBB2-21: squish to 0.97 at once, spring back to 1 on release.
            .scaleEffect(configuration.isPressed && !reduce ? Motion.Scale.press : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.swell, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.press(); return }
                sweep = 0
                ring = 1
                withAnimation(.easeOut(duration: 0.32)) { sweep = 1 }
                withAnimation(.easeOut(duration: 0.2).delay(0.3)) { ring = 0 }
            }
    }
}

// MARK: - Primary / secondary

/// White primary button with black text (Play, trailer).
struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    var height: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                // QBB2-19 (Liquid Glass UI Action Button): the icon melts into the button while it is held.
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .bold)).meltsOnPress() }
                Text(title).font(Typo.button())
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            // Mix: the one primary action is a white capsule (QBB2-19 had 8 pt corners).
            .background(.white, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(SweepPressStyle())
    }
}

/// Dark secondary button with a fine border.
struct SecondaryButton: View {
    let title: String
    var icon: String? = nil
    var height: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .bold)) }
                Text(title).font(Typo.button())
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            // Mix: secondary actions are glass capsules.
            .background(SiteGlass(shape: Capsule()))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// Round icon button (no scale: stays pixel sharp).
struct CircleButton: View {
    let icon: String
    var size: CGFloat = 36
    var filled = false
    /// QBB2-11: on the black page a crisp solid grey circle with a bright white chevron (no see-through glass,
    /// no blur). Glass stays for buttons that sit over pictures.
    var solid = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: (size * 0.4).rounded(), weight: .bold))
                .foregroundStyle(filled ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background {
                    if filled {
                        Circle().fill(Color.white)
                    }
                }
                // QBB2-19: Liquid Glass (interactive on iOS 26) for every non-white round button.
                .modifier(OptionalGlass(on: !filled, shape: Circle()))
                .frame(width: max(44, size), height: max(44, size))
        }
        // QBB2-19: the interactive glass swells by itself on iOS 26; the white one swells with the jelly press.
        .buttonStyle(JellyPressStyle(glass: !filled))
    }
}

// MARK: - My Box button: dark with "+" → white with a black checkmark; the label changes with it

struct BoxButton: View {
    enum Look { case wide, icon }
    let saved: Bool
    var look: Look = .wide
    var height: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.confirm()
            action()
        } label: {
            // Icon and label side by side in one row (the drawn check used to sit on top of the text and read as a
            // chevron): a plain checkmark symbol beside "في صندوقي", a plus beside "صندوقي".
            HStack(spacing: 8) {
                Image(systemName: saved ? "checkmark" : "plus")
                    .font(.system(size: 15, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18, height: 18)
                if look == .wide {
                    Text(saved ? L("في صندوقي") : L("صندوقي"))
                        .font(Typo.button())
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(saved ? Theme.onAccent : Color.white)
            .frame(maxWidth: look == .wide ? .infinity : height)
            .frame(width: look == .icon ? height : nil, height: height)
            // Mix: a capsule - a circle in the icon look, a pill in the wide one.
            .background {
                ZStack {
                    SiteGlass(shape: Capsule())
                    Capsule().fill(Color.white).opacity(saved ? 1 : 0)
                }
            }
            .contentShape(Capsule())
            .animation(Motion.reduceMotion ? Motion.fade : Motion.control, value: saved)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(saved ? L("في صندوقي") : L("أضف لصندوقي"))
        .accessibilityValue(saved ? "saved" : "empty")
    }
}

// MARK: - Share: the icon lifts and settles

struct LiftPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed && !Motion.reduceMotion ? -3 : 0)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.swell, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.press() }
            }
    }
}

struct ShareIconButton: View {
    let url: URL
    let title: String
    var size: CGFloat = 48

    var body: some View {
        ShareLink(item: url, subject: Text(title)) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(SiteGlass(shape: Circle()))
        }
        .buttonStyle(LiftPressStyle())
        .accessibilityLabel(L("مشاركة"))
    }
}

// MARK: - Mute (inside the button: the speaker swaps with a quick symbol replace)

struct MuteButton: View {
    let muted: Bool
    let action: () -> Void
    /// The visible circle; the 44 pt tap area is centred on it.
    static let size: CGFloat = 30

    var body: some View {
        Button(action: action) {
            // QBB2-19: small - a 30 pt circle with a 13 pt speaker (was 36 / 14), Liquid Glass on iOS 26 (dark
            // see-through circle before). The tap area stays 44 pt.
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.size, height: Self.size)
                .background { MuteButtonSurface() }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(JellyPressStyle(glass: true))
        .accessibilityLabel(muted ? L("تشغيل الصوت") : L("كتم الصوت"))
        .accessibilityValue(muted ? "muted" : "sound")
    }
}

/// The mute circle's surface: system glass (dark tint so the white speaker reads on any picture) on iOS 26, the
/// old dark see-through circle with a light rim before.
private struct MuteButtonSurface: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(Glass.regular.tint(Color.black.opacity(0.35)).interactive(), in: Circle())
        } else {
            Circle().fill(Color.black.opacity(0.55))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        }
    }
}

/// QBB2-11: the header of a list page (platform, genre, list, country): back button, logo and title on one row,
/// normal sizes, even spacing, on the page margins. The system bar is hidden on these pages (its round glass back
/// button sat alone on a row above the title and looked washed out on the black page).
struct PageHeaderRow: View {
    let title: String
    var logoPath: String? = nil
    var showsLogo = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var pushed

    var body: some View {
        HStack(spacing: 12) {
            if pushed {
                CircleButton(icon: "chevron.backward", size: Theme.headerIcon, solid: true) { dismiss() }
                    .frame(width: Theme.headerIcon, height: Theme.headerIcon)
                    .accessibilityLabel(L("رجوع"))
                    .accessibilityIdentifier("page.back")
            }
            if showsLogo {
                PlatformLogo(path: logoPath, size: 30, radius: 8)
            }
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .frame(height: 44)
        .padding(.horizontal, Theme.pad)
    }
}

/// Liquid Glass only when `on` (white filled buttons stay solid white).
struct OptionalGlass<S: InsettableShape>: ViewModifier {
    let on: Bool
    let shape: S
    func body(content: Content) -> some View {
        if on { content.liquidGlass(shape) } else { content }
    }
}
