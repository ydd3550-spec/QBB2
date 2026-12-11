import SwiftUI
import QBKit

// QBB2-9: beside Play on a title's page, two square glass buttons of the same height that answer inside
// themselves (no toast, nothing written): شاهدته (mark as watched) and تنزيل (save for offline).

/// شاهدته: an empty check that turns into a white square with a black check (like صندوقي), and back.
struct WatchedButton: View {
    let watched: Bool
    /// QBB2-17: as tall as Play (44 on the title page).
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.confirm()
            action()
        } label: {
            Image(systemName: watched ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: size >= CGFloat(44) ? CGFloat(19) : CGFloat(16), weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(watched ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background {
                    ZStack {
                        SiteGlass(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white).opacity(watched ? 1 : 0)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .animation(Motion.reduceMotion ? Motion.fade : Motion.control, value: watched)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityLabel(watched ? L("شاهدته") : L("علّمه كمُشاهد"))
        .accessibilityValue(watched ? "watched" : "none")
    }
}

/// تنزيل: an arrow; while it saves, a thin white ring fills around it inside the same square; when saved, a
/// check. A title with no link that can be saved makes it shake gently (nothing written).
struct DownloadButton: View {
    let record: DownloadList.Record?
    let shakes: Int
    /// QBB2-17: the wide grey تنزيل of the title page (ring + a word for the state); the square is kept for others.
    var wide = false
    var height: CGFloat = 48
    let action: () -> Void

    private var state: DownloadList.State? { record?.state }

    var body: some View {
        Button {
            Haptics.press()
            action()
        } label: {
            if wide {
                HStack(spacing: 8) {
                    DownloadRing(state: state, fraction: record?.fraction ?? 0, size: 18)
                    Text(wideTitle).font(.system(size: 15, weight: .semibold)).lineLimit(1).monospacedDigit()
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(Theme.control2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                // QBB2-26: an 18 pt ring in the 36 pt square of the compact action bar.
                DownloadRing(state: state, fraction: record?.fraction ?? 0, size: height >= CGFloat(44) ? CGFloat(24) : CGFloat(18))
                    .foregroundStyle(.white)
                    .frame(width: height, height: height)
                    .siteGlass(12)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .buttonStyle(PressStyle(haptic: false))
        .shake(shakes)
        .accessibilityLabel(L("تنزيل"))
        .accessibilityValue(value)
    }

    private var wideTitle: String {
        switch state {
        case .some(.done): return L("تم التنزيل")
        case .some(.downloading): return "\(Int(((record?.fraction ?? 0) * 100).rounded(.down)))%"
        case .some(.finding): return L("جارٍ التجهيز")
        case .some(.paused), .some(.stopped): return L("متوقف")
        case .none: return L("تنزيل")
        }
    }

    private var value: String {
        switch state {
        case .some(.done): return "done"
        case .some(.downloading): return "downloading"
        case .some(.finding): return "finding"
        case .some(.stopped): return "stopped"
        case .some(.paused): return "paused"
        case .none: return "none"
        }
    }
}

/// The App Store's download look (item 10b): a thin ring that fills with the progress and a small square in the
/// middle while it downloads (tap = pause); paused shows the ring where it stopped and a down arrow (tap = go on);
/// done shows a check. Black, white and grey only.
struct DownloadRing: View {
    let state: DownloadList.State?
    let fraction: Double
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            switch state {
            case .some(.done):
                Image(systemName: "checkmark").font(.system(size: size * 0.66, weight: .bold))
            case .some(.finding):
                RingSpinner(size: size)
            case .some(.downloading), .some(.paused), .some(.stopped):
                Circle().stroke(Color.white.opacity(0.22), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: fraction)
                if state == .downloading {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: size * 0.32, height: size * 0.32)
                } else {
                    Image(systemName: "arrow.down").font(.system(size: size * 0.42, weight: .heavy))
                }
            case .none:
                Image(systemName: "arrow.down").font(.system(size: size * 0.66, weight: .bold))
            }
        }
        .frame(width: size, height: size)
        .environment(\.layoutDirection, .leftToRight)
        .transaction { $0.animation = nil }
    }
}

// MARK: - QBB2-17: the info sheet (ⓘ on a title's page)

/// The title, its IMDb rating (read from Cinemeta, the lists add-on the app already ships with; hidden when there is
/// none) and TMDB score, the genres, age rating, status and length, the makers, then the whole cast with photos and
/// the characters they play. A tap on a person closes the sheet and opens their page.
struct DetailsInfoSheet: View {
    let item: MediaItem
    let details: MediaDetails?
    let onPerson: (CastMember) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var imdb: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(item.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 56)
                HStack {
                    CircleButton(icon: "xmark", size: 32, solid: true) { dismiss() }
                        .accessibilityLabel(L("إغلاق"))
                        .accessibilityIdentifier("info.close")
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 8)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    ratings
                    if let genres = details?.genres, !genres.isEmpty {
                        block(L("التصنيف"), genres.joined(separator: " · "))
                    }
                    if let facts = factsLine {
                        block(L("تفاصيل"), facts)
                    }
                    if let people = details?.directors, !people.isEmpty {
                        block(item.kind == .movie ? L("إخراج") : L("صناعة"), people.joined(separator: "، "))
                    }
                    if let cast = details?.cast, !cast.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L("طاقم التمثيل")).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                            ForEach(Array(cast.enumerated()), id: \.element.id) { i, c in
                                Button { onPerson(c) } label: { castRow(c) }
                                    .buttonStyle(FlatPressStyle())
                                    .accessibilityIdentifier("info.cast.\(i)")
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.layer1.ignoresSafeArea())
        .screenID("details.infoSheet")
        .task { await loadIMDb() }
    }

    private var ratings: some View {
        HStack(spacing: 14) {
            if item.ratingText != nil { RatingRing(rating: item.shownRating, size: 44) }
            if let imdb {
                RatingPill(label: "IMDb", value: imdb, color: Color(red: 0.96, green: 0.77, blue: 0.09))
                    .accessibilityIdentifier("info.imdb")
            }
            if item.rating > 0 {
                RatingPill(label: "TMDB", value: "\(Int((item.rating * 10).rounded()))%",
                           color: Color(red: 0.0, green: 0.82, blue: 0.75))
                    .accessibilityIdentifier("info.tmdb")
            }
            Spacer(minLength: 0)
        }
    }

    private var factsLine: String? {
        var parts: [String] = [item.kind == .movie ? L("فيلم") : L("مسلسل")]
        if let y = item.year { parts.append(y) }
        if item.kind == .movie, let r = Format.runtime(details?.runtime) { parts.append(r) }
        if item.kind == .tv, let s = Format.seasons(details?.seasonCount) { parts.append(s) }
        if let c = details?.certification { parts.append(c) }
        if item.kind == .tv, let st = Format.status(details?.status) { parts.append(st) }
        return parts.joined(separator: " · ")
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text3)
            Text(text).readingFont(15, weight: .semibold).foregroundStyle(Theme.text)
        }
    }

    private func castRow(_ c: CastMember) -> some View {
        HStack(spacing: 12) {
            RemoteImage(path: c.profilePath, kind: .profile, width: 44, height: 44)
                .frame(width: 44, height: 44)
                .background(Theme.cardHigh)
                .overlay {
                    if c.profilePath == nil {
                        Image(systemName: "person.fill").font(.system(size: 16)).foregroundStyle(Theme.text3)
                    }
                }
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                if !c.role.isEmpty {
                    Text(c.role).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text3)
        }
        .contentShape(Rectangle())
    }

    /// IMDb rating from Cinemeta (keyless, already used by the app for lists). Nothing shows when it has none.
    private func loadIMDb() async {
        guard let tmdb = AppState.current?.tmdb,
              let id = try? await tmdb.imdbID(item.kind, item.tmdbID), id.hasPrefix("tt"),
              let url = URL(string: "https://v3-cinemeta.strem.io/meta/\(item.kind == .movie ? "movie" : "series")/\(id).json")
        else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = obj["meta"] as? [String: Any] else { return }
        let raw = (meta["imdbRating"] as? String) ?? (meta["imdbRating"] as? Double).map { String(format: "%.1f", $0) }
        if let raw, let v = Double(raw), v > 0 {
            withAnimation(Motion.fade) { imdb = String(format: "%.1f", v) }
        }
    }
}

/// QBB2-19 (TryBox): the score badges on the title page - IMDb (yellow tag) and TMDB (teal tag) with their values,
/// in one line. IMDb comes from Cinemeta (keyless); a badge with no value is left out.
struct DetailsRatingsRow: View {
    let item: MediaItem
    @State private var imdb: String?

    var body: some View {
        HStack(spacing: 16) {
            if let imdb {
                RatingPill(label: "IMDb", value: imdb, color: Color(red: 0.96, green: 0.77, blue: 0.09))
                    .accessibilityIdentifier("details.imdb")
            }
            if item.rating > 0 {
                RatingPill(label: "TMDB", value: "\(Int((item.rating * 10).rounded()))%",
                           color: Color(red: 0.0, green: 0.82, blue: 0.75))
                    .accessibilityIdentifier("details.tmdb")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: item.rating > 0 || imdb != nil ? 26 : 0)
        .task(id: item.id) { imdb = await IMDbRating.load(item) }
    }
}

/// IMDb rating from Cinemeta (keyless, already used by the app for lists), kept for the session. nil when none.
@MainActor
enum IMDbRating {
    static func load(_ item: MediaItem) async -> String? { await CinemetaMeta.load(item)?.rating }
}

/// QBB2-58: what the title page takes from Cinemeta's meta (one keyless request per title, kept for the session,
/// shared by everyone asking at the same time): the IMDb rating and each episode's thumbnail ("S:E" -> link).
struct CinemetaInfo: Sendable {
    let rating: String?
    let thumbs: [String: URL]

    func thumb(season: Int, episode: Int) -> URL? { thumbs["\(season):\(episode)"] }
}

@MainActor
enum CinemetaMeta {
    private static var cache: [String: Task<CinemetaInfo?, Never>] = [:]

    static func load(_ item: MediaItem) async -> CinemetaInfo? {
        if let t = cache[item.id] { return await t.value }
        let t = Task<CinemetaInfo?, Never> { await fetch(item) }
        cache[item.id] = t
        let v = await t.value
        if v == nil { cache[item.id] = nil }   // offline or a timeout: asked again next time
        return v
    }

    private static func fetch(_ item: MediaItem) async -> CinemetaInfo? {
        guard let tmdb = AppState.current?.tmdb,
              let id = try? await tmdb.imdbID(item.kind, item.tmdbID), id.hasPrefix("tt"),
              let url = URL(string: "https://v3-cinemeta.strem.io/meta/\(item.kind == .movie ? "movie" : "series")/\(id).json")
        else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return await Task.detached(priority: .utility) { CinemetaMeta.parse(data) }.value
    }

    nonisolated private static func parse(_ data: Data) -> CinemetaInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = obj["meta"] as? [String: Any] else { return nil }
        let raw = (meta["imdbRating"] as? String) ?? (meta["imdbRating"] as? Double).map { String(format: "%.1f", $0) }
        let rating = raw.flatMap { Double($0) }.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
        var thumbs: [String: URL] = [:]
        for v in meta["videos"] as? [[String: Any]] ?? [] {
            guard let s = (v["season"] as? Int) ?? (v["season"] as? String).flatMap({ Int($0) }),
                  let e = (v["episode"] as? Int) ?? (v["number"] as? Int) ?? (v["episode"] as? String).flatMap({ Int($0) }),
                  let t = v["thumbnail"] as? String, let u = URL(string: t), u.scheme?.hasPrefix("http") == true
            else { continue }
            thumbs["\(s):\(e)"] = u
        }
        return CinemetaInfo(rating: rating, thumbs: thumbs)
    }
}

/// A small coloured label tag and its value ("IMDb 8.4", "TMDB 82%").
private struct RatingPill: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: label)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.black)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .background(color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(verbatim: value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
