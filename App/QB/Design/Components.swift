import SwiftUI
import QBKit

// MARK: - Buttons

/// White primary button with black text (Play).
struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    var height: CGFloat = 46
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
            .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

/// Dark secondary button with a fine border.
struct SecondaryButton: View {
    let title: String
    var icon: String? = nil
    var height: CGFloat = 46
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
            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 0.5))
        }
        .buttonStyle(PressStyle())
    }
}

/// Round icon button (36pt circle in a 44pt hit area).
struct CircleButton: View {
    let icon: String
    var size: CGFloat = 36
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(filled ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background(filled ? Color.white : Theme.cardHigh, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: filled ? 0 : 0.5))
                .frame(width: max(44, size), height: max(44, size))
        }
        .buttonStyle(PressStyle(scale: 0.94))
    }
}

/// Home category pill (DESIGN: 40pt tall, radius 13, gradient fill, 0.5pt border; selected white with black text).
struct CategoryPill: View {
    let title: String
    var selected = false
    var menu = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            if menu {
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 8, weight: .bold))
            }
        }
        .foregroundStyle(selected ? Color.black : Color.white)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous)
                .fill(selected
                      ? AnyShapeStyle(Color.white)
                      : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(0.21), Color.white.opacity(0.13)], startPoint: .top, endPoint: .bottom)))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous)
            .strokeBorder(Color.white.opacity(selected ? 0 : 0.28), lineWidth: 0.5))
        .contentShape(Rectangle())
    }
}

/// Segmented control: capsule track, white selected segment with black text.
struct Segmented<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { value in
                Button {
                    withAnimation(Motion.open) { selection = value }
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
            }
        }
        .padding(3)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

// MARK: - Section header

struct SectionHeader: View {
    let title: String
    var route: Route? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typo.section()).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 8)
            if let route {
                NavigationLink(value: route) {
                    HStack(spacing: 3) {
                        Text(L("عرض الكل")).font(Typo.caption())
                        Image(systemName: "chevron.forward").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Theme.control, in: Capsule())
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, Theme.pad)
    }
}

// MARK: - Cards

/// Portrait poster 2:3 with a fine border.
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 118

    var body: some View {
        RemoteImage(path: item.posterPath, kind: .poster, width: width)
            .frame(width: width, height: width * 1.5)
            .background(Theme.placeholder)
            .overlay { if item.posterPath == nil { TitleFallback(title: item.title) } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .accessibilityLabel(item.title)
    }
}

/// Wide 16:9 card with the title over a dark foot.
struct WideCard: View {
    let item: MediaItem
    var width: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop, width: width, height: width * 9 / 16)
                .frame(width: width, height: width * 9 / 16)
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

/// Top 10: big outlined number beside the poster.
struct Top10Card: View {
    let item: MediaItem
    let rank: Int
    var posterWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .bottom, spacing: -18) {
            OutlinedNumber(text: "\(rank)", size: posterWidth * 1.05)
                .frame(width: rank == 10 ? posterWidth * 1.05 : posterWidth * 0.62, alignment: .trailing)
                .environment(\.layoutDirection, .leftToRight)
            PosterCard(item: item, width: posterWidth)
        }
        .accessibilityLabel("\(rank). \(item.title)")
    }
}

struct OutlinedNumber: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let font = Font.system(size: size, weight: .heavy, design: .rounded)
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                Text(text).font(font).foregroundStyle(Color.white.opacity(0.55))
                    .offset(x: cos(a) * 1.6, y: sin(a) * 1.6)
            }
            Text(text).font(font).foregroundStyle(Color.black)
        }
        .lineLimit(1)
        .fixedSize()
        .offset(y: size * 0.12)
        .accessibilityHidden(true)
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

// MARK: - Skeletons (static, same size as the real content so nothing jumps)

struct SkeletonBox: View {
    var width: CGFloat? = nil
    let height: CGFloat
    var radius: CGFloat = Theme.Radius.poster
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.placeholder)
            .frame(width: width, height: height)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.05), lineWidth: 0.5))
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
                .foregroundStyle(Theme.red)
                .frame(width: 56, height: 56)
                .background(Theme.red.opacity(0.16), in: Circle())
            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
        }
        .padding(.vertical, 30)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.red.opacity(0.28), lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
    }
}

struct ErrorRetry: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text2)
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            Button(action: retry) {
                Text(L("إعادة المحاولة"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
