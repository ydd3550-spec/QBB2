import SwiftUI
import UIKit
import CoreText
import CoreImage
import QBKit

/// Home category chip (QBB2-17, TryBox look): a dark rounded chip with a fine rim; selected is white with black
/// text. 36pt tall, 44pt hit.
struct CategoryPill: View {
    let title: String
    var selected = false
    var menu = false
    /// Off when the page draws one sliding white background for the selected pill.
    var drawsSelection = true

    var body: some View {
        HStack(spacing: 5) {
            if menu {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(selected ? Color.black : Color.white)
        .padding(.horizontal, 15)
        .frame(height: Theme.pillHeight)
        .background {
            // QBB2-26: the chips float over the hero, so the unselected ones are Liquid Glass (a light, non-interactive
            // pane - no blur nested in another), the selected one solid white. QBB2-19 had solid grey #2C2D2F.
            // Mix: every chip is a capsule.
            if selected {
                Capsule().fill(drawsSelection ? Color.white : Color.clear)
            } else {
                SiteGlass(shape: Capsule())
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .animation(Motion.control, value: selected)
    }
}

/// Segmented control: capsule track, white selected segment slides (spring) under the labels.
struct Segmented<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    var idPrefix: String = "segment"
    @Namespace private var ns
    /// QBB2-19 (Liquid Glass UI Tabs): on iOS 26 the white capsule lets go while it travels - a clear glass lens
    /// slides across, magnifying the label under it - and settles white again on the new segment.
    @StateObject private var lens = LensTravel()

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, value in
                let on: Bool = selection == value
                let white: Bool = on && !lens.moving
                Button {
                    guard selection != value else { return }
                    Haptics.tick()
                    lens.kick()
                    withAnimation(lens.moving ? GlassMotion.lens : Motion.control) { selection = value }
                } label: {
                    Text(title(value))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(white ? Color.black : Color.white)
                        .lensMagnified(on && lens.moving)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background {
                            if on {
                                Capsule().fill(Color.white).opacity(white ? 1 : 0).matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .overlay {
                            if on {
                                GlassLens(shape: Capsule(), on: lens.moving).matchedGeometryEffect(id: "lens", in: ns)
                            }
                        }
                        // QBB2-14 (feel): the tap area covers the whole control (its 4 pt rim and the gaps between
                        // segments, which used to drop taps); the layout and the look stay exactly the same.
                        .padding(.vertical, 4)
                        .padding(.horizontal, 2)
                        .contentShape(Rectangle())
                        .padding(.vertical, -4)
                        .padding(.horizontal, -2)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(idPrefix).\(i)")
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        // QBB2-19 (TryBox): a solid dark grey track (44 pt tall), the white selected capsule slides inside it.
        .background(Theme.control2, in: Capsule())
    }
}

/// Mix underline tabs (in-page view switches: search الكل / أفلام / مسلسلات, صندوقي filters): 17 pt labels at the
/// leading edge, the chosen one white and bold with a 3 pt red line under it that slides to the new tab, the others
/// in the third text level, all on one hairline. Same identifiers (`idPrefix.i`) and selected trait as `Segmented`.
struct UnderlineTabs<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    var idPrefix: String = "segment"
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 24) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, value in
                let on: Bool = selection == value
                Button {
                    guard selection != value else { return }
                    Haptics.tick()
                    withAnimation(Motion.control) { selection = value }
                } label: {
                    VStack(spacing: 10) {
                        Text(title(value))
                            .font(.system(size: 17, weight: on ? .bold : .semibold))
                            .foregroundStyle(on ? Theme.text : Theme.text3)
                            .lineLimit(1)
                            .fixedSize()
                        ZStack {
                            if on {
                                Capsule().fill(Theme.red).frame(height: 3).matchedGeometryEffect(id: "line", in: ns)
                            } else {
                                Color.clear.frame(height: 3)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .frame(minHeight: 44, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(idPrefix).\(i)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
    }
}

// MARK: - Section header (one look everywhere: title, optional count, "عرض الكل")

struct SectionHeader: View {
    let title: String
    var route: Route? = nil
    var id: String? = nil
    /// QBB2-17: an optional small count beside the title (صندوقي sections).
    var count: Int? = nil

    /// Mix (Apple TV shelves): "title ›" - 20 pt bold; when the row has a full list, the title and its chevron are
    /// the link to it (the old "عرض الكل" target, same identifier, VoiceOver still says "عرض الكل").
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let route {
                NavigationLink(value: route) {
                    HStack(spacing: 4) {
                        titleText
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text3)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(title)
                .accessibilityHint(L("عرض الكل"))
                .accessibilityIdentifier("seeAll.\(id ?? title)")
            } else {
                titleText
            }
            if let count {
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.text3)
                    .contentTransition(.numericText(value: Double(count)))
            }
            Spacer(minLength: 8)
        }
        .frame(height: 32)
        .padding(.horizontal, Theme.pad)
    }

    private var titleText: some View {
        Text(title).font(Typo.section()).foregroundStyle(Theme.text).lineLimit(1)
    }
}

// MARK: - Cards

/// Portrait poster 2:3 with a fine border.
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 120
    /// Mix: the seasonal snow cap (Christmas rows only, see `Seasonal`).
    var snow = false

    var body: some View {
        RemoteImage(path: item.posterPath, kind: .poster, width: width)
            .frame(width: width, height: (width * 1.5).rounded())
            .background(Theme.placeholder)
            .overlay { if item.posterPath == nil { TitleFallback(title: item.title, year: item.year) } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            .snowCap(snow, cornerRadius: Theme.Radius.poster)
            .accessibilityLabel(item.title)
    }
}

/// Wide 16:9 card with the title under it.
struct WideCard: View {
    let item: MediaItem
    var width: CGFloat = 256

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                        width: width, height: (width * 9 / 16).rounded(), quality: .row)
                .frame(width: width, height: (width * 9 / 16).rounded())
                .background(Theme.placeholder)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                CardMetaText(item: item)
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Top 10, Mix (design/styles/mix/src/s_home.py `top10card`, top10-home.png / top10-sheet.png): a huge outlined
/// numeral on the poster's leading side (the right in Arabic). The numeral is exactly as tall as the poster - its cap
/// height (measured from the font, not the point size) equals the poster height - with its top on the poster's top
/// and its bottom on the poster's bottom; the poster overlaps the numeral's inner edge by 26 pt. "10" keeps the same
/// height with tighter tracking.
struct Top10Card: View {
    let item: MediaItem
    let rank: Int
    var posterWidth: CGFloat = RowMetrics.top10

    /// How far the poster overlaps the numeral's inner edge.
    static let tuck: CGFloat = 26

    /// The card's height: the poster plus the outline's outset above and below (so the stroke is never clipped).
    static func height(posterWidth: CGFloat) -> CGFloat { (posterWidth * 1.5).rounded() + RankNumber.outset * 2 }

    /// Width the numeral takes beside the poster (its outline box less the part under the poster).
    static func numberWidth(rank: Int, posterWidth: CGFloat) -> CGFloat {
        glyphWidth(rank: rank, posterWidth: posterWidth) - tuck
    }

    static func glyphWidth(rank: Int, posterWidth: CGFloat) -> CGFloat {
        let size = RankNumber.size(glyphHeight: (posterWidth * 1.5).rounded())
        return (RankNumber.outline("\(rank)", size: size).boundingBoxOfPath.width + RankNumber.outset * 2).rounded(.up)
    }

    var body: some View {
        let posterHeight = (posterWidth * 1.5).rounded()
        HStack(alignment: .bottom, spacing: -Self.tuck) {
            RankNumber(text: "\(rank)", size: RankNumber.size(glyphHeight: posterHeight))
                // The glyph's own bottom (not its stroke) stands on the poster's bottom line.
                .alignmentGuide(.bottom) { d in d[.bottom] - RankNumber.outset }
            PosterCard(item: item, width: posterWidth)
                .zIndex(1)
        }
        .padding(.vertical, RankNumber.outset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("المرتبة %@", "\(rank)") + "، " + item.title)
    }
}

/// The Top 10 numeral, drawn in two layers from the glyph outline (CoreText path): a 6 pt white stroke at 62 % behind,
/// then the solid black glyph on top, so only the outer 3 pt of the stroke shows and a glyph's own overlapping
/// contours (the "4") never draw crossing lines inside it.
struct RankNumber: View {
    let text: String
    let size: CGFloat
    static let stroke: CGFloat = 6
    static let outset: CGFloat = stroke / 2

    var body: some View {
        let path = Self.outline(text, size: size)
        let box = path.boundingBoxOfPath
        let shape = GlyphShape(path: path)
        ZStack {
            shape.stroke(Color.white.opacity(0.62), style: StrokeStyle(lineWidth: Self.stroke, lineJoin: .round))
            shape.fill(Color.black)
        }
        .frame(width: box.width + Self.outset * 2, height: box.height + Self.outset * 2)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel(L("المرتبة %@", text))
    }

    /// The heavy system font (Inter 800 in the mock).
    static func font(_ size: CGFloat) -> UIFont { UIFont.systemFont(ofSize: size, weight: .heavy) }

    /// How tall the numeral stands against the poster: a little shorter than the poster (it was the full height and
    /// read too big beside the card).
    static let heightRatio: CGFloat = 0.88

    /// The point size whose drawn digits (round ones' overshoot included, so "10" is never taller than "1")
    /// are `heightRatio` of `glyphHeight` tall.
    static func size(glyphHeight: CGFloat) -> CGFloat {
        let digits = outline("0123456789", size: 100).boundingBoxOfPath.height
        let target = glyphHeight * heightRatio
        return digits > 0 ? (100 * target / digits) : target * 1.4
    }

    /// Tracking for two digits ("10"): the mock's -10 px at 302 px.
    static func tracking(_ text: String, size: CGFloat) -> CGFloat { text.count > 1 ? -10 * size / 302 : 0 }

    nonisolated(unsafe) private static var cache: [String: CGPath] = [:]

    /// The digits as one outline, moved so its box starts at (outset, outset), top-down coordinates.
    /// Called from view bodies (main thread only).
    static func outline(_ text: String, size: CGFloat) -> CGPath {
        let key = "\(text)|\(Int(size * 10))"
        if let hit = cache[key] { return hit }
        let uiFont = font(size)
        let attr = NSAttributedString(string: text, attributes: [.font: uiFont as CTFont,
                                                                 .kern: tracking(text, size: size)])
        let line = CTLineCreateWithAttributedString(attr)
        let glyphs = CGMutablePath()
        let runs = (CTLineGetGlyphRuns(line) as? [CTRun]) ?? []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let runFont = uiFont as CTFont
            var ids = [CGGlyph](repeating: 0, count: count)
            var points = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &ids)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &points)
            for i in 0..<count {
                guard let g = CTFontCreatePathForGlyph(runFont, ids[i], nil) else { continue }
                let t = CGAffineTransform(translationX: points[i].x, y: points[i].y)
                glyphs.addPath(g, transform: t)
            }
        }
        // Flip to top-down and move the box to (outset, outset).
        let box = glyphs.boundingBoxOfPath
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX + outset, ty: box.maxY + outset)
        let out = glyphs.copy(using: &flip) ?? glyphs
        cache[key] = out
        return out
    }
}

private struct GlyphShape: Shape {
    let path: CGPath
    func path(in rect: CGRect) -> Path { Path(path) }
}

/// Shown on a card with no artwork (QBB2-17, TryBox look): the title and its year centred on the dark card.
struct TitleFallback: View {
    let title: String
    var year: String? = nil
    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.8)
            if let year {
                Text(year)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text3)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(white: 0.08), Color(white: 0.04)], startPoint: .top, endPoint: .bottom))
    }
}

enum MetaLine {
    /// QBB2-26 (compact): a browse card's one line - "2024 • 7.8 ★" (year, rating; no type, tags or description).
    static func card(_ item: MediaItem) -> String {
        var parts: [String] = []
        if let y = item.year { parts.append(y) }
        if let r = item.ratingText { parts.append("\(r) ★") }
        return parts.joined(separator: " • ")
    }

    /// "فيلم · 2024 · ★ 7.8"
    static func short(_ item: MediaItem) -> String {
        var parts = [item.kind == .movie ? L("فيلم") : L("مسلسل")]
        if let y = item.year { parts.append(y) }
        if let r = item.ratingText { parts.append("★ \(r)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Rating ring (white on a dark grey track, fills to the score with a count-up, once per appearance)

private struct CountingNumber: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var size: CGFloat

    var body: some View {
        Text(String(format: "%.1f", value))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct RatingRing: View {
    let rating: Double
    var size: CGFloat = 46
    @State private var progress: Double = 0
    @Environment(\.contentReveals) private var reveals

    var body: some View {
        // Already-there content shows the full ring and score at once (no count-up after the card lands).
        let p = reveals ? progress : 1
        return ZStack {
            Circle().stroke(Theme.Site.ringTrack, lineWidth: 4)
            Circle()
                .trim(from: 0, to: p * min(1, rating / 10))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CountingNumber(value: p * rating, size: (size * 0.3).rounded())
        }
        .frame(width: size, height: size)
        .onAppear {
            guard reveals else { return }
            progress = 0
            withAnimation(Motion.reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.35)) { progress = 1 }
        }
        .onDisappear { progress = 0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("التقييم %@", String(format: "%.1f", rating)))
        .accessibilityIdentifier("rating")
    }
}

/// Small white star + score for cards and peeks.
struct GoldScore: View {
    let text: String
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
            Text(text).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Info chips (staggered reveal) and genre chips (refined outline)

struct InfoChip: View {
    let text: String
    var icon: String? = nil
    var strong = false
    var index = 0

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
            Text(text).font(.system(size: 12, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(strong ? Color.black : Color.white)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(strong ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.cardHigh), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: strong ? 0 : Theme.hair))
        .riseIn(index)
    }
}

struct GenreChip: View {
    let text: String
    var index = 0
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.38), lineWidth: 1))
            .riseIn(index)
    }
}

/// A thin bar that draws in from the start when it appears.
struct DrawBar: View {
    let fraction: Double
    var color: Color = Theme.accent
    var height: CGFloat = 4
    @State private var shown = false

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule().fill(color)
                    .frame(width: max(height, (g.size.width * min(1, max(0, fraction)) * (shown ? 1 : 0)).rounded()))
                    .opacity(shown ? 1 : 0)
            }
        }
        .frame(height: height)
        .onAppear {
            withAnimation(Motion.reduceMotion ? .easeOut(duration: 0.2) : Motion.expoOut(0.35)) { shown = true }
        }
    }
}

// MARK: - Skeletons (same size as the real content so nothing jumps, with a soft moving sheen)

struct SkeletonBox: View {
    var width: CGFloat? = nil
    let height: CGFloat
    var radius: CGFloat = Theme.Radius.poster
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.placeholder)
            .frame(width: width, height: height)
            .shimmer()
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.05), lineWidth: Theme.hair))
            .accessibilityHidden(true)
    }
}

// MARK: - States

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 56, height: 56)
                .background(Color.white.opacity(0.12), in: Circle())
            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
            Text(message).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
        }
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .oledSurface(24)
        .padding(.horizontal, Theme.pad)
    }
}

/// Error with a retry button that shakes gently when the retry fails again.
struct ErrorRetry: View {
    let message: String
    let retry: () -> Void
    @State private var shakes = 0

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text2)
            Text(message).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            Button {
                retry()
                shakes += 1
            } label: {
                Text(L("إعادة المحاولة"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(PressStyle())
            .shake(shakes)
            .accessibilityIdentifier("retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

// MARK: - Platform logo (its own brand colours)

/// A streaming service's logo in its ORIGINAL brand colours (his rule, QBB2-9: the one exception to the black and
/// white interface, logos only). Same rounded tile as before. A square app-icon logo (TMDB's usual) fills the
/// tile; any other shape is fitted inside it, never stretched or cropped. Decoded at the tile's exact pixel size, so
/// it stays sharp.
struct PlatformLogo: View {
    let path: String?
    let size: CGFloat
    /// Ignored since QBB2-19: every logo tile is an Apple app-icon squircle, 22.37% of its shorter side.
    var radius: CGFloat? = nil
    /// QBB2-17: a wide tile (TryBox's تصفح حسب المنصة) - `size` is its height, this its width; the logo is fitted.
    var wideWidth: CGFloat? = nil
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let w = wideWidth ?? size
        let tile = Squircle.shape(min(w, size))
        ZStack {
            Theme.cardHigh
            if let image {
                // QBB2-19: always fitted whole with air around it, never cropped or stretched, and never drawn larger
                // than its own pixels. A square app-icon logo gets its own squircle corners inside the tile.
                let iw = image.size.width / max(1, scale), ih = image.size.height / max(1, scale)
                let square = ih > 0 && abs(iw / ih - 1) < 0.06
                let inset = (min(w, size) * (wideWidth == nil ? 0.14 : 0.22)).rounded()
                let boxW = min(w - inset * 2, iw), boxH = min(size - inset * 2, ih)
                // QBB2-20: the picture gets its exact fitted size, and the rounded corners are cut on THAT frame.
                // Before, the corners were cut on the box it was fitted into; in the wide Home tiles the box is wider
                // than a square app icon, so the rounding fell in empty air and the icon kept its hard square
                // corners. A square icon gets the app-icon squircle, any other logo softly rounded corners, so no
                // logo ever shows a hard edge.
                let fit: CGFloat = min(boxW / max(1, iw), boxH / max(1, ih), CGFloat(1))
                let fw: CGFloat = (iw * fit).rounded(), fh: CGFloat = (ih * fit).rounded()
                let corner: CGFloat = square ? Squircle.radius(min(fw, fh)) : (min(fw, fh) * CGFloat(0.12)).rounded()
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: fw, height: fh)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .transition(.opacity)
            }
        }
        .frame(width: w, height: size)
        .clipShape(tile)
        .overlay(tile.strokeBorder(Color.white.opacity(0.12), lineWidth: Theme.hair))
        .task(id: path) { await load() }
        .accessibilityHidden(true)
    }

    private func load() async {
        let w = wideWidth ?? size
        let plan = RemoteImage.plan(path: path, kind: .logo, width: w, height: size, aspect: w / size)
        guard let url = plan.url else { return }
        let key = "\(url.absoluteString)#\(plan.pixel)#color"
        if let hit = LogoTone.cached(key) { image = hit; return }
        guard let raw = await ImagePipeline.shared.image(url, pixel: plan.pixel) else { return }
        guard !Task.isCancelled else { return }
        LogoTone.store(raw, key)
        withAnimation(Motion.fade) { image = raw }
    }
}

/// QBB2-19: the Apple app-icon corner - 22.37% of the side, continuous - for every platform and service logo tile.
enum Squircle {
    static func radius(_ side: CGFloat) -> CGFloat { (side * 0.2237 * 2).rounded() / 2 }
    static func shape(_ side: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius(side), style: .continuous)
    }
}

enum LogoTone {
    nonisolated(unsafe) private static var images: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func cached(_ key: String) -> UIImage? {
        lock.lock(); defer { lock.unlock() }
        return images[key]
    }

    static func store(_ image: UIImage, _ key: String) {
        lock.lock(); defer { lock.unlock() }
        images[key] = image
    }
}

/// QBB2-26 (compact): the one metadata line under a browse / row card - "Year • Rating ★", 11 pt, muted grey (45 %),
/// one line. Laid out left-to-right so the numbers and the star never flip in Arabic.
struct CardMetaText: View {
    let item: MediaItem

    var body: some View {
        Text(MetaLine.card(item))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.text3)
            .lineLimit(1)
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
    }
}

/// Mix: a 40 pt glass circle with one icon - the trailing action of a sheet row (download, add). Decorative: the row
/// itself is the button and carries the label.
struct MixRoundIcon: View {
    let icon: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: (size * 0.4).rounded(), weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(SiteGlass(shape: Circle()))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Mix: a flat list row on a sheet or grouped list - no tile behind it, a one-pixel hairline under it, the whole
    /// row tappable.
    func mixListRow() -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
            .contentShape(Rectangle())
    }
}
