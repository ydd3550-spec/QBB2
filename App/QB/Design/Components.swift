import SwiftUI
import UIKit
import QBKit

/// Home category pill (40pt hit, 38pt tall, radius 13, gradient fill, 0.5pt border; selected white with black text).
struct CategoryPill: View {
    let title: String
    var selected = false
    var menu = false
    /// Off when the page draws one sliding white background for the selected pill.
    var drawsSelection = true

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            if menu {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
        }
        .foregroundStyle(selected ? Color.black : Color.white)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous)
                .fill(selected
                      ? AnyShapeStyle(drawsSelection ? Color.white : Color.clear)
                      : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.11)], startPoint: .top, endPoint: .bottom)))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous)
            .strokeBorder(Color.white.opacity(selected ? 0 : 0.26), lineWidth: 0.5))
        .contentShape(Rectangle())
        .animation(Motion.snappy, value: selected)
    }
}

/// Segmented control: capsule track, white selected segment slides (spring) under the labels.
struct Segmented<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    var idPrefix: String = "segment"
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, value in
                Button {
                    guard selection != value else { return }
                    Haptics.tick()
                    withAnimation(Motion.snappy) { selection = value }
                } label: {
                    Text(title(value))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selection == value ? Color.black : Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background {
                            if selection == value {
                                Capsule().fill(Color.white).matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(idPrefix).\(i)")
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.layer2, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

// MARK: - Section header (one look everywhere: title, optional count, "عرض الكل")

struct SectionHeader: View {
    let title: String
    var route: Route? = nil
    var id: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Capsule().fill(Theme.accent).frame(width: 3, height: 16)
            Text(title).font(Typo.section()).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 8)
            if let route {
                NavigationLink(value: route) {
                    HStack(spacing: 4) {
                        Text(L("عرض الكل")).font(Typo.caption())
                        Image(systemName: "chevron.forward").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Theme.control, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("seeAll.\(id ?? title)")
            }
        }
        .frame(height: 32)
        .padding(.horizontal, Theme.pad)
    }
}

// MARK: - Cards

/// Portrait poster 2:3 with a fine border.
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 120

    var body: some View {
        RemoteImage(path: item.posterPath, kind: .poster, width: width)
            .frame(width: width, height: (width * 1.5).rounded())
            .background(Theme.placeholder)
            .overlay { if item.posterPath == nil { TitleFallback(title: item.title) } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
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
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(MetaLine.short(item)).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Top 10: a huge outlined number with grey depth; the poster overlaps it.
struct Top10Card: View {
    let item: MediaItem
    let rank: Int
    var posterWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .bottom, spacing: rank == 10 ? -34 : -28) {
            OutlinedNumber(text: "\(rank)", size: (posterWidth * 1.12).rounded())
                .frame(width: rank == 10 ? posterWidth * 1.1 : posterWidth * 0.66, alignment: .trailing)
                .environment(\.layoutDirection, .leftToRight)
                .zIndex(0)
            PosterCard(item: item, width: posterWidth)
                .zIndex(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank). \(item.title)")
    }
}

/// Stroked number with an extruded grey shadow for depth. Drawn once per number and size into a bitmap
/// (cached for the session), so each Top 10 card shows one picture instead of eleven text layers: less to draw
/// while scrolling, and a much smaller element tree for UI queries.
struct OutlinedNumber: View {
    let text: String
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image = OutlinedNumberCache.image(text: text, size: size, scale: displayScale) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: image.size.width, height: image.size.height)
            } else {
                OutlinedNumberArt(text: text, size: size).drawingGroup()
            }
        }
        .offset(y: size * 0.14)
        .accessibilityHidden(true)
    }
}

/// The number itself: two grey depth layers, an eight-way white outline, a dark face.
struct OutlinedNumberArt: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let font = Font.system(size: size, weight: .black, design: .rounded)
        ZStack {
            Text(text).font(font).foregroundStyle(Theme.depth2).offset(x: 6, y: 6)
            Text(text).font(font).foregroundStyle(Theme.depth1).offset(x: 3, y: 3)
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                Text(text).font(font).foregroundStyle(Color.white)
                    .offset(x: cos(a) * 1.8, y: sin(a) * 1.8)
            }
            Text(text).font(font)
                .foregroundStyle(LinearGradient(colors: [Color(white: 0.10), Color.black], startPoint: .top, endPoint: .bottom))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(8)
        .environment(\.layoutDirection, .leftToRight)
    }
}

@MainActor
enum OutlinedNumberCache {
    private static var store: [String: UIImage] = [:]

    static func image(text: String, size: CGFloat, scale: CGFloat) -> UIImage? {
        let s = scale > 0 ? scale : 3
        let key = "\(text)|\(Int(size * 10))|\(Int(s * 10))"
        if let hit = store[key] { return hit }
        let renderer = ImageRenderer(content: OutlinedNumberArt(text: text, size: size))
        renderer.scale = s
        renderer.isOpaque = false
        guard let image = renderer.uiImage else { return nil }
        store[key] = image
        return image
    }
}


/// Shown on a card with no artwork.
struct TitleFallback: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.text2)
            .multilineTextAlignment(.center)
            .padding(8)
    }
}

enum MetaLine {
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
            Circle().stroke(Color(white: 0.22), lineWidth: 4)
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
            withAnimation(Motion.reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.6)) { progress = 1 }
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
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: strong ? 0 : 0.5))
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
            withAnimation(Motion.reduceMotion ? .easeOut(duration: 0.2) : Motion.expoOut(0.7).delay(0.1)) { shown = true }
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
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.05), lineWidth: 0.5))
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
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
        }
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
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
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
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
