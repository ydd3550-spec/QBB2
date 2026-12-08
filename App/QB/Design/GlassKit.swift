import SwiftUI

// QBB2-19: the behaviours of the Liquid Glass UI web kit (liquidglass.onemorethink.dev), done natively with iOS 26
// Liquid Glass. Every glass call is behind `#available(iOS 26.0, *)`; older systems keep the look they had. Reduce
// Motion turns the springs and the travelling lens off (a plain fade or an instant change). Nothing here shows a
// toast; feedback stays inside the control.

// MARK: - Shared springs

enum GlassMotion {
    /// Menu / popover / select: the glass pours out of its button and settles a little past its size ("neck" feel).
    static var pour: Animation { Motion.reduceMotion ? Motion.fade : .spring(response: 0.42, dampingFraction: 0.74) }
    /// Closing runs the same way back, calmer.
    static var fold: Animation { Motion.reduceMotion ? Motion.fade : .spring(response: 0.34, dampingFraction: 0.9) }
    /// Tabs / chips / switches: the lens travels.
    static var lens: Animation { Motion.reduceMotion ? Motion.fade : .spring(response: 0.36, dampingFraction: 0.78) }

    /// True on iOS 26 with Reduce Motion off: the moving glass behaviours run.
    static var lensEnabled: Bool {
        if #available(iOS 26.0, *) { return !Motion.reduceMotion }
        return false
    }

    /// True on iOS 26 (system glass is there).
    static var hasGlass: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
}

// MARK: - Tabs: the selection travels as a glass lens

/// Holds "the lens is moving" for a tab strip: true from a tap until the lens has landed (about 0.42 s), then the
/// resting look (white chip, red line…) comes back under it. Never true before iOS 26 or with Reduce Motion.
@MainActor
final class LensTravel: ObservableObject {
    @Published private(set) var moving: Bool = false
    private var settle: Task<Void, Never>?

    func kick() {
        guard GlassMotion.lensEnabled else { return }
        moving = true
        settle?.cancel()
        settle = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { self?.moving = false }
        }
    }
}

/// The travelling lens itself: clear glass (a hint of tint) while `on`, nothing otherwise. Put it in an overlay of
/// the selected item with a matchedGeometryEffect so it slides from one item to the next; it never takes touches.
struct GlassLens<S: InsettableShape>: View {
    let shape: S
    let on: Bool
    var tint: Color? = nil

    var body: some View {
        if #available(iOS 26.0, *) {
            if on {
                Color.clear
                    .glassEffect(GlassLens.glass(tint), in: shape)
                    .scaleEffect(CGFloat(1.06))
                    .allowsHitTesting(false)
            } else {
                Color.clear.allowsHitTesting(false)
            }
        } else {
            Color.clear.allowsHitTesting(false)
        }
    }

    @available(iOS 26.0, *)
    static func glass(_ tint: Color?) -> Glass {
        if let tint { return Glass.clear.tint(tint.opacity(0.25)) }
        return Glass.clear
    }
}

extension View {
    /// The label under a moving lens is magnified a little (about 6 %), as the web kit's lens bends what it passes.
    func lensMagnified(_ on: Bool) -> some View {
        scaleEffect(on ? CGFloat(1.06) : CGFloat(1))
    }

    /// QBB2-21: the tab bar's lens while it glides - a little wider and a touch flatter (8 % / -3 %), like a drop of
    /// glass pulled along, settling back to round when it lands. Never before iOS 26 or with Reduce Motion (the lens
    /// never moves then).
    func lensStretched(_ on: Bool) -> some View {
        scaleEffect(x: on ? CGFloat(1.08) : CGFloat(1), y: on ? CGFloat(0.97) : CGFloat(1))
    }
}

// MARK: - Menus, selects, popovers: the surface grows out of its own button

/// The glass a menu surface (or the button it grows from) wears on iOS 26: TryBox dark tint so text reads.
enum GlassSurfaceStyle {
    case menu, field, badge, sheet, control, player, playerList, playerSide

    var tint: Color {
        switch self {
        case .menu: return Color(red: 38 / 255, green: 38 / 255, blue: 40 / 255).opacity(0.72)
        case .field: return Theme.control2.opacity(0.55)
        case .badge: return Color.white.opacity(0.10)
        case .sheet: return Theme.Site.panel.opacity(0.6)
        case .control: return Theme.control2.opacity(0.5)
        case .player: return Color.black.opacity(0.28)
        case .playerList: return Color(red: 30 / 255, green: 30 / 255, blue: 32 / 255).opacity(0.62)
        case .playerSide: return Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255).opacity(0.7)
        }
    }
}

/// System glass in `shape` with a TryBox tint, carrying a glassEffectID so a surface and its button morph into each
/// other inside one GlassEffectContainer. Before iOS 26 the `fallback` background is drawn instead (the old look).
struct GlassSurface<S: InsettableShape, F: View>: ViewModifier {
    let shape: S
    let style: GlassSurfaceStyle
    var id: String? = nil
    var ns: Namespace.ID? = nil
    var interactive: Bool = false
    let fallback: F

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let id, let ns {
                content
                    .glassEffect(glass, in: shape)
                    .glassEffectID(id, in: ns)
            } else {
                content.glassEffect(glass, in: shape)
            }
        } else {
            content.background { fallback }
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        let g: Glass = Glass.regular.tint(style.tint)
        return interactive ? g.interactive() : g
    }
}

extension View {
    /// Glass surface (iOS 26) or the old background (before). `id` + `ns` let it morph with its button.
    func glassSurface<S: InsettableShape, F: View>(_ shape: S, style: GlassSurfaceStyle, id: String? = nil,
                                                   in ns: Namespace.ID? = nil, interactive: Bool = false,
                                                   @ViewBuilder fallback: () -> F) -> some View {
        modifier(GlassSurface(shape: shape, style: style, id: id, ns: ns, interactive: interactive, fallback: fallback()))
    }

    /// Groups glass so shapes with the same glassEffectID morph (iOS 26; nothing before).
    @ViewBuilder
    func glassMorphGroup(spacing: CGFloat = CGFloat(0)) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}

extension AnyTransition {
    /// A menu, select or popover: it grows out of the point it came from (`anchor`, the button) narrowing slower
    /// than it shortens - the edge facing the menu runs ahead - and folds back the same way. Reduce Motion: a fade.
    static func pourOut(from anchor: UnitPoint) -> AnyTransition {
        if Motion.reduceMotion { return .opacity }
        return .modifier(active: GenieFold(progress: 0, anchor: anchor, reduce: false),
                         identity: GenieFold(progress: 1, anchor: anchor, reduce: false))
    }
}

// MARK: - Checkbox: the check mark under a cap of clear glass

/// A check mark sitting under a small cap of clear glass (iOS 26); the plain mark before.
struct GlassCheck: View {
    var color: Color = Theme.red
    var size: CGFloat = 13

    var body: some View {
        let mark = Image(systemName: "checkmark")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
        if #available(iOS 26.0, *) {
            mark
                .frame(width: size + CGFloat(10), height: size + CGFloat(10))
                .glassEffect(Glass.clear, in: Circle())
        } else {
            mark
        }
    }
}

// MARK: - Badge: a small glass badge

extension View {
    /// A small badge (HD, 4K, a count): glass with its text read through it on iOS 26; `fallback` before.
    func glassBadge<S: InsettableShape, F: View>(_ shape: S, @ViewBuilder fallback: () -> F) -> some View {
        glassSurface(shape, style: .badge, fallback: fallback)
    }
}

// MARK: - Input: the clear button is a droplet

/// The ⨯ of a text field, as the web kit's Input: on iOS 26 a small drop of glass that pinches off the field's end
/// when there is text and melts back in when it is cleared (same GlassEffectContainer as the field). Before iOS 26
/// the plain ⨯ symbol, as it was.
struct ClearDroplet: View {
    let visible: Bool
    var tint: Color = Theme.text2
    var iconSize: CGFloat = 16
    var hitWidth: CGFloat = 32
    let id: String
    let ns: Namespace.ID
    let label: String
    let action: () -> Void

    var body: some View {
        if visible {
            Button(action: action) {
                dropletIcon
                    .frame(width: hitWidth, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle())
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .transition(ClearDroplet.appear)
        }
    }

    /// Pinches off (grows from small) and melts back; a fade with Reduce Motion.
    static var appear: AnyTransition {
        if Motion.reduceMotion { return AnyTransition.opacity }
        return AnyTransition.scale(scale: 0.4).combined(with: AnyTransition.opacity)
    }

    @ViewBuilder
    private var dropletIcon: some View {
        if #available(iOS 26.0, *) {
            Image(systemName: "xmark")
                .font(.system(size: iconSize * 0.62, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: iconSize + CGFloat(8), height: iconSize + CGFloat(8))
                .glassEffect(Glass.regular.tint(GlassSurfaceStyle.field.tint).interactive(), in: Circle())
                .glassEffectID("droplet.\(id)", in: ns)
        } else {
            Image(systemName: "xmark.circle.fill").font(.system(size: iconSize)).foregroundStyle(tint)
        }
    }
}

// MARK: - Action button: the icon melts into the body on press

private struct PressedKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    /// True while the button around this label is held (set by MeltPressStyle / SweepPressStyle).
    var qbPressed: Bool {
        get { self[PressedKey.self] }
        set { self[PressedKey.self] = newValue }
    }
}

/// Reads `qbPressed`: while held, the icon sinks into the button (smaller, fainter) and springs back on release.
/// iOS 26 only; before (and with Reduce Motion) the icon stays as it is.
private struct MeltOnPress: ViewModifier {
    @Environment(\.qbPressed) private var pressed

    func body(content: Content) -> some View {
        let melt: Bool = pressed && GlassMotion.lensEnabled
        content
            .scaleEffect(melt ? CGFloat(0.72) : CGFloat(1))
            .opacity(melt ? 0.45 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.62), value: melt)
    }
}

extension View {
    /// The web kit's Action Button: the icon melts into the body while the button is held.
    func meltsOnPress() -> some View { modifier(MeltOnPress()) }
}

// MARK: - Dialogs and sheets

extension View {
    /// A sheet's surface: the system Liquid Glass sheet on iOS 26 (the app runs dark, so it is dark glass), the solid
    /// colour it had before.
    @ViewBuilder
    func glassSheetBackground(_ solid: Color) -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            presentationBackground(solid)
        }
    }
}

// MARK: - Slide to confirm (destructive actions)

/// The web kit's Slide to Confirm: a glass thumb dragged to the end of its track runs one deliberate action; let go
/// early and it springs back. Built as a small trailing control (148 x 34). Fallback: a dark track with a white
/// thumb. VoiceOver: a button that runs the action.
struct SlideToConfirm: View {
    let title: String
    let id: String
    let action: () -> Void
    @State private var drag: CGFloat = 0

    static let width: CGFloat = 148
    static let height: CGFloat = 34
    private static let thumb: CGFloat = 30

    var body: some View {
        let travel: CGFloat = SlideToConfirm.width - SlideToConfirm.thumb - CGFloat(4)
        let x: CGFloat = min(max(0, drag), travel)
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.red.opacity(0.18 + 0.5 * Double(x / max(1, travel))))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.leading, SlideToConfirm.thumb)
                .opacity(1 - Double(x / max(1, travel)))
            thumbView
                .offset(x: CGFloat(2) + x)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { v in drag = v.translation.width }
                        .onEnded { _ in
                            if drag >= travel * CGFloat(0.9) {
                                drag = travel
                                Haptics.success()
                                action()
                            } else {
                                withAnimation(Motion.reduceMotion ? Motion.fade : .spring(response: 0.35, dampingFraction: 0.6)) { drag = 0 }
                            }
                        }
                )
        }
        .frame(width: SlideToConfirm.width, height: SlideToConfirm.height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var thumbView: some View {
        let icon = Image(systemName: "chevron.right.2")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: SlideToConfirm.thumb, height: SlideToConfirm.thumb)
        if #available(iOS 26.0, *) {
            icon.glassEffect(Glass.regular.tint(Theme.red.opacity(0.55)).interactive(), in: Circle())
        } else {
            icon.background(Theme.red, in: Circle())
        }
    }
}

// MARK: - Small helpers

/// Flattens a surface into one layer before iOS 26 (so a fading list fades as one piece). On iOS 26 the surface is
/// system glass, which must keep reading what is behind it, so nothing is flattened there.
struct FlatBeforeGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.compositingGroup()
        }
    }
}

// MARK: - Accordion: a row that opens grows into a glass card

/// The web kit's Accordion on a list row: while `open`, the row lifts into a card of dark glass (inset 6 pt, 14 pt
/// corners) that holds its content; closed, it is the plain row it was. iOS 26 only; before, nothing changes.
struct AccordionCard: ViewModifier {
    let open: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background {
                    if open {
                        Color.clear
                            .glassEffect(Glass.regular.tint(GlassSurfaceStyle.control.tint), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .padding(open ? CGFloat(6) : CGFloat(0))
        } else {
            content
        }
    }
}

extension View {
    func accordionCard(_ open: Bool) -> some View { modifier(AccordionCard(open: open)) }
}

extension AnyTransition {
    /// An accordion card's content: it arrives rising a little once the card has room (a fade with Reduce Motion).
    static var accordionContent: AnyTransition {
        if Motion.reduceMotion { return .opacity }
        return .opacity.combined(with: .offset(y: -8))
    }
}

// MARK: - Button group: related actions in one body of glass

/// The web kit's Button Group: the items lie plain in ONE body of interactive glass, and a press on any of them swells
/// the whole body. iOS 26 only (6 pt more room above and below, 8 pt in from the sides); before, nothing changes.
struct ButtonGroupGlass: ViewModifier {
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .padding(.vertical, 6)
                .glassEffect(Glass.regular.tint(GlassSurfaceStyle.control.tint).interactive(),
                             in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .padding(.horizontal, 8)
        } else {
            content
        }
    }
}

// MARK: - Dialog: a sheet-like pane of dark glass

/// The web kit's Dialog pane for the app's own sheets (Settings): on iOS 26 dark Liquid Glass tinted with the
/// sheet colour, running under the home indicator; the solid sheet colour before.
struct SheetGlass: View {
    let solid: Color

    var body: some View {
        if #available(iOS 26.0, *) {
            // QBB2-20: a near-opaque tint over the glass, so the page behind never reads through the pane (Home's
            // rows showed through it); the glass keeps only its light and edge.
            Color.clear
                .ignoresSafeArea(edges: .bottom)
                .glassEffect(Glass.regular.tint(solid.opacity(0.97)), in: Rectangle())
                .background(solid.opacity(0.9).ignoresSafeArea(edges: .bottom))
        } else {
            solid.ignoresSafeArea(edges: .bottom)
        }
    }
}
