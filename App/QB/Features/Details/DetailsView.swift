import SwiftUI
import QBKit

struct DetailsView: View {
    let item: MediaItem
    @EnvironmentObject private var app: AppState

    var body: some View {
        DetailsContent(item: item, tmdb: app.tmdb)
    }
}

private struct DetailsContent: View {
    @StateObject private var model: DetailsModel
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.openURL) private var openURL
    @State private var storyExpanded = false

    init(item: MediaItem, tmdb: TMDBClient) {
        _model = StateObject(wrappedValue: DetailsModel(item: item, tmdb: tmdb))
    }

    /// Card data at once, richer data when it arrives.
    private var item: MediaItem { model.details?.item ?? model.item }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    header(w: w)
                    VStack(alignment: .leading, spacing: 26) {
                        titleBlock.riseIn(0)
                        actions.riseIn(1)
                        story.riseIn(2)
                        if let error = model.error, model.details == nil {
                            ErrorRetry(message: error) { Task { await model.load() } }
                        }
                        if item.kind == .tv { seasonsSection(w: w) }
                        castSection
                        similarSection(w: w)
                    }
                    .padding(.top, -36)
                    TabBarSpacer()
                }
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    // MARK: header

    private func header(w: CGFloat) -> some View {
        let h = w * 0.78
        return ZStack(alignment: .bottom) {
            RemoteImage(path: item.backdropPath ?? model.item.backdropPath, kind: .backdrop, width: w, height: h)
                .frame(width: w, height: h)
                .background(Theme.placeholder)
                .clipped()
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                                   .init(color: .clear, location: 0.3),
                                   .init(color: .clear, location: 0.55),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: w, height: h)
    }

    // MARK: title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let logo = model.details?.logoPath {
                RemoteImage(path: logo, kind: .logo, width: 240, height: 84, mode: .fit)
                    .frame(width: 240, height: 84)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(item.title)
                Text(item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text2)
            } else {
                Text(item.title)
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(Theme.text)
                    .lineLimit(3)
            }
            metaRow
            if let genres = model.details?.genres, !genres.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(genres, id: \.self) { g in
                            Text(g)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(Theme.control, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            if let r = item.ratingText {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.red)
                    Text(r).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                }
            }
            ForEach(metaParts, id: \.self) { part in
                Text(part).font(Typo.secondary()).foregroundStyle(Theme.text2)
            }
            Text(item.kind == .movie ? L("فيلم") : L("مسلسل"))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.hairlineStrong, lineWidth: 1))
        }
        .lineLimit(1)
    }

    private var metaParts: [String] {
        var parts: [String] = []
        if let y = item.year { parts.append(y) }
        if item.kind == .movie {
            if let r = Format.runtime(model.details?.runtime) { parts.append(r) }
        } else if let s = Format.seasons(model.details?.seasonCount) {
            parts.append(s)
        }
        return parts
    }

    // MARK: actions

    private var actions: some View {
        let saved = library.contains(item)
        return VStack(spacing: 10) {
            if let key = model.details?.trailerKey, let url = URL(string: "https://www.youtube.com/watch?v=\(key)") {
                PrimaryButton(title: L("شاهد الإعلان"), icon: "play.fill") { openURL(url) }
            }
            HStack(spacing: 10) {
                SecondaryButton(title: saved ? L("في صندوقي") : L("أضف لصندوقي"), icon: saved ? "checkmark" : "plus") {
                    app.toggleLibrary(item)
                }
                if let url = URL(string: "https://www.themoviedb.org/\(item.kind.rawValue)/\(item.tmdbID)") {
                    ShareLink(item: url, subject: Text(item.title)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 0.5))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(L("مشاركة"))
                }
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    // MARK: story

    private var story: some View {
        let text = model.details?.overview ?? item.overview
        let lang = model.details?.overviewLanguage ?? L10n.language.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            if let tagline = model.details?.tagline, !tagline.isEmpty {
                Text(tagline).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).italic()
            }
            if text.isEmpty {
                if model.details != nil {
                    Text(L("ما فيه قصة مكتوبة لهذا العمل بعد")).font(Typo.body()).foregroundStyle(Theme.text3)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBox(height: 12, radius: 4)
                        SkeletonBox(height: 12, radius: 4)
                        SkeletonBox(width: 180, height: 12, radius: 4)
                    }
                }
            } else {
                Text(text)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(Theme.text)
                    .lineLimit(storyExpanded ? nil : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textDirection(lang)
                    .fixedSize(horizontal: false, vertical: true)
                if text.count > 180 {
                    Button {
                        withAnimation(Motion.open) { storyExpanded.toggle() }
                    } label: {
                        Text(storyExpanded ? L("أقل") : L("المزيد"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.text)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            if let people = model.details?.directors, !people.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.kind == .movie ? L("إخراج:") : L("صناعة:")).foregroundStyle(Theme.text3)
                    Text(people.joined(separator: "، ")).foregroundStyle(Theme.text2).lineLimit(2)
                }
                .font(Typo.secondary())
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    // MARK: seasons

    @ViewBuilder
    private func seasonsSection(w: CGFloat) -> some View {
        if let seasons = model.details?.seasons, !seasons.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: L("الحلقات"))
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(seasons) { s in
                            let selected = model.season == s.number
                            Button {
                                withAnimation(Motion.open) { model.season = s.number }
                                Task { await model.loadSeason(s.number) }
                            } label: {
                                Text(s.number == 0 ? L("حلقات خاصة") : L("الموسم %@", "\(s.number)"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(selected ? Color.black : Color.white)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(selected ? Color.white : Theme.control, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: selected ? 0 : 0.5))
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                episodesList(w: w)
            }
        }
    }

    @ViewBuilder
    private func episodesList(w: CGFloat) -> some View {
        let n = model.season ?? 1
        if let eps = model.episodes[n] {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(eps) { ep in EpisodeRow(episode: ep) }
            }
            .padding(.horizontal, Theme.pad)
            .transition(.opacity)
        } else if let err = model.episodesError[n] {
            ErrorRetry(message: err) { Task { await model.loadSeason(n) } }
        } else {
            VStack(spacing: 16) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 12) {
                        SkeletonBox(width: 136, height: 77, radius: 8)
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBox(width: 140, height: 12, radius: 4)
                            SkeletonBox(width: 80, height: 10, radius: 4)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
        }
    }

    // MARK: cast

    @ViewBuilder
    private var castSection: some View {
        if let cast = model.details?.cast, !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: L("طاقم التمثيل"))
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(cast) { c in
                            VStack(spacing: 6) {
                                RemoteImage(path: c.profilePath, kind: .profile, width: 72, height: 72)
                                    .frame(width: 72, height: 72)
                                    .background(Theme.cardHigh)
                                    .overlay {
                                        if c.profilePath == nil {
                                            Image(systemName: "person.fill").font(.system(size: 24)).foregroundStyle(Theme.text3)
                                        }
                                    }
                                    .clipShape(Circle())
                                    .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.5))
                                Text(c.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                if !c.role.isEmpty {
                                    Text(c.role).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text3).lineLimit(1)
                                }
                            }
                            .frame(width: 84)
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: similar

    @ViewBuilder
    private func similarSection(w: CGFloat) -> some View {
        if let similar = model.details?.similar, !similar.isEmpty {
            let col = floor((w - Theme.pad * 2 - 20) / 3)
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: L("أعمال مشابهة"))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 10), count: 3), spacing: 12) {
                    ForEach(similar) { s in
                        NavigationLink(value: Route.title(s)) {
                            PosterCard(item: s, width: col)
                        }
                        .buttonStyle(CardPressStyle())
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
    }
}

private struct EpisodeRow: View {
    let episode: Episode

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                RemoteImage(path: episode.stillPath, kind: .still, width: 136, height: 77)
                    .frame(width: 136, height: 77)
                    .background(Theme.placeholder)
                    .overlay {
                        if episode.stillPath == nil {
                            Image(systemName: "film").font(.system(size: 18)).foregroundStyle(Theme.text3)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(episode.number). \(episode.name.isEmpty ? L("الحلقة %@", "\(episode.number)") : episode.name)")
                        .font(Typo.rowTitle())
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    if let r = Format.runtime(episode.runtime) {
                        Text(r).font(Typo.secondary()).foregroundStyle(Theme.text2)
                    }
                }
                Spacer(minLength: 0)
            }
            if !episode.overview.isEmpty {
                Text(episode.overview)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textDirection(Self.language(of: episode.overview))
            }
        }
    }

    /// Arabic letters → "ar", otherwise "en" (an English story filled in for a missing Arabic one).
    static func language(of text: String) -> String {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } ? "ar" : "en"
    }
}
