import SwiftUI
import QBKit

/// One Home row. Loads when it comes near the screen (LazyVStack), shows a same-size skeleton until then.
struct HomeRow: View {
    let spec: RowSpec
    @ObservedObject var model: HomeModel

    var body: some View {
        let state = model.state(spec)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: spec.title, route: seeAll)
            ZStack(alignment: .topLeading) {
                switch spec.style {
                case .platforms:
                    platforms
                default:
                    switch state {
                    case .loading:
                        skeleton.transition(.opacity)
                    case .failed(let message):
                        failed(message).transition(.opacity)
                    case .loaded(let items):
                        cards(items).transition(.opacity)
                    }
                }
            }
            .animation(Motion.reveal, value: stateKey(state))
        }
        .task { await model.load(spec) }
    }

    private func stateKey(_ s: RowState) -> Int {
        switch s {
        case .loading: 0
        case .failed: 1
        case .loaded(let items): 2 + items.count
        }
    }

    private var seeAll: Route? {
        switch spec.style {
        case .platforms, .top10: nil
        default: .list(title: spec.title, path: spec.path, query: spec.query, kind: spec.kind)
        }
    }

    // MARK: cards

    private func cards(_ items: [MediaItem]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spec.style == .top10 ? 4 : 10) {
                ForEach(Array(items.prefix(spec.style == .top10 ? 10 : 20).enumerated()), id: \.element.id) { i, item in
                    NavigationLink(value: Route.title(item)) {
                        card(item, rank: i + 1)
                    }
                    .buttonStyle(CardPressStyle())
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .frame(height: rowHeight)
    }

    @ViewBuilder
    private func card(_ item: MediaItem, rank: Int) -> some View {
        switch spec.style {
        case .top10: Top10Card(item: item, rank: rank, posterWidth: RowMetrics.top10)
        case .wide: WideCard(item: item, width: RowMetrics.wide)
        case .bigPoster: PosterCard(item: item, width: RowMetrics.bigPoster)
        default: PosterCard(item: item, width: RowMetrics.poster)
        }
    }

    private var rowHeight: CGFloat {
        switch spec.style {
        case .top10: RowMetrics.top10 * 1.5 + 4
        case .wide: RowMetrics.wide * 9 / 16 + 48
        case .bigPoster: RowMetrics.bigPoster * 1.5
        case .platforms: RowMetrics.platform + 26
        case .poster: RowMetrics.poster * 1.5
        }
    }

    // MARK: skeleton / error

    private var skeleton: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(0..<6, id: \.self) { _ in
                switch spec.style {
                case .wide:
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBox(width: RowMetrics.wide, height: RowMetrics.wide * 9 / 16, radius: Theme.Radius.card)
                        SkeletonBox(width: 140, height: 12, radius: 4)
                        SkeletonBox(width: 90, height: 10, radius: 4)
                    }
                case .bigPoster:
                    SkeletonBox(width: RowMetrics.bigPoster, height: RowMetrics.bigPoster * 1.5)
                case .top10:
                    SkeletonBox(width: RowMetrics.top10, height: RowMetrics.top10 * 1.5).padding(.leading, 60)
                default:
                    SkeletonBox(width: RowMetrics.poster, height: RowMetrics.poster * 1.5)
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: rowHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }

    private func failed(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text2)
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(2)
            Spacer(minLength: 8)
            Button {
                Task { await model.retry(spec) }
            } label: {
                Text(L("إعادة المحاولة"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 16)
        .frame(height: 72)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
    }

    // MARK: platforms

    private var platforms: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                if model.platforms.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonBox(width: RowMetrics.platform, height: RowMetrics.platform, radius: 20)
                    }
                } else {
                    ForEach(model.platforms) { p in
                        NavigationLink(value: Route.platform(p)) {
                            VStack(spacing: 8) {
                                RemoteImage(path: p.logoPath, kind: .logo, width: RowMetrics.platform, height: RowMetrics.platform, aspect: 1)
                                    .frame(width: RowMetrics.platform, height: RowMetrics.platform)
                                    .background(Theme.cardHigh)
                                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.4), radius: 8, x: 0, y: 4)
                                Text(p.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                                    .frame(width: RowMetrics.platform)
                            }
                        }
                        .buttonStyle(CardPressStyle())
                        .accessibilityLabel(p.name)
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .frame(height: rowHeight)
        .animation(Motion.reveal, value: model.platforms.count)
    }
}
