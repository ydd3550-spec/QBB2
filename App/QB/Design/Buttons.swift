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
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .inset(by: 1.25)
                    .trim(from: 0, to: reduce ? 1 : sweep)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .opacity(ring)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduce ? Motion.Scale.press : 1)
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : Motion.snappy, value: configuration.isPressed)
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
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .bold)) }
                Text(title).font(Typo.button())
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 0.5))
        }
        .buttonStyle(PressStyle())
    }
}

/// Round icon button (no scale: stays pixel sharp).
struct CircleButton: View {
    let icon: String
    var size: CGFloat = 36
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: (size * 0.4).rounded(), weight: .bold))
                .foregroundStyle(filled ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background(filled ? Color.white : Theme.cardHigh, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: filled ? 0 : 0.5))
                .frame(width: max(44, size), height: max(44, size))
        }
        .buttonStyle(FlatPressStyle())
    }
}

// MARK: - My Box button: "+" draws out, a white fill sweeps in, a black check draws itself, the label cross-fades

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
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.16))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent, Theme.accentSoft], startPoint: .top, endPoint: .bottom))
                    .scaleEffect(x: saved ? 1 : 0.001, y: 1, anchor: .leading)
                    .opacity(saved ? 1 : 0)
                HStack(spacing: 8) {
                    ZStack {
                        PlusShape()
                            .trim(from: 0, to: saved ? 0 : 1)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .animation(.easeOut(duration: 0.16), value: saved)
                        CheckShape()
                            .trim(from: 0, to: saved ? 1 : 0)
                            .stroke(Theme.onAccent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            .animation(saved ? .easeOut(duration: 0.26).delay(0.08) : .easeOut(duration: 0.12), value: saved)
                    }
                    .frame(width: 16, height: 16)
                    if look == .wide {
                        Text(saved ? L("في صندوقي") : L("صندوقي"))
                            .font(Typo.button())
                            .foregroundStyle(saved ? Theme.onAccent : Color.white)
                            .contentTransition(.opacity)
                            .animation(Motion.fade, value: saved)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(saved ? Color.clear : Theme.hairlineStrong, lineWidth: 0.5))
            .frame(maxWidth: look == .wide ? .infinity : height)
            .frame(width: look == .icon ? height : nil, height: height)
            .animation(Motion.reduceMotion ? Motion.fade : Motion.snappy, value: saved)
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
            .animation(configuration.isPressed ? Motion.smoothOut(Motion.Duration.micro) : .spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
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
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 0.5))
        }
        .buttonStyle(LiftPressStyle())
        .accessibilityLabel(L("مشاركة"))
    }
}

// MARK: - Mute (inside the button: the speaker swaps with a quick symbol replace)

struct MuteButton: View {
    let muted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .background(Color.black.opacity(0.55), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityLabel(muted ? L("تشغيل الصوت") : L("كتم الصوت"))
        .accessibilityValue(muted ? "muted" : "sound")
    }
}
