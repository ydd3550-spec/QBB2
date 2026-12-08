import SwiftUI
import QBKit

// QBB2-23: the discovery controls under the search field - one scrollable row of glass chips (filters, «اختر لي
// عشوائياً», the four moods) - the filter sheet, the "understood" line for a sentence, and the «ليش يناسب مزاجك»
// badge. No toasts; every state shows inside its own control. Sizes are fixed (no measuring feeding state back).

extension SearchMood {
    var title: String {
        switch self {
        case .adrenaline: L("حماس وأدرينالين")
        case .mindBending: L("تفكير وغموض")
        case .space: L("رحلة فضائية")
        case .family: L("سهرة عائلية")
        }
    }

    var icon: String {
        switch self {
        case .adrenaline: "flame.fill"
        case .mindBending: "brain.head.profile"
        case .space: "moon.stars.fill"
        case .family: "sofa.fill"
        }
    }
}

/// One tactile Liquid Glass chip (white when on, as the segmented control's chip).
struct SearchGlassChip: View {
    let title: String
    let icon: String
    var on = false
    var badge: Int = 0
    var busy = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            HStack(spacing: 6) {
                if busy {
                    RingSpinner(dark: on, size: CGFloat(14))
                } else {
                    Image(systemName: icon).font(.system(size: 12, weight: .bold))
                }
                if !title.isEmpty { Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(on ? Color.white : Color.black)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(on ? Color.black : Color.white, in: Circle())
                }
            }
            .foregroundStyle(on ? Color.black : Theme.text)
            .padding(.horizontal, title.isEmpty ? CGFloat(10) : CGFloat(12))
            .frame(minWidth: 34)
            .frame(height: 34)
            .background { if on { Capsule().fill(Color.white) } }
            .glassSurface(Capsule(), style: .control, interactive: true) {
                Capsule().fill(Theme.layer2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(JellyPressStyle(haptic: false, glass: true))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Filters, surprise and moods in one row that scrolls sideways. The row is never narrower than the screen (a
/// right-to-left scroll row narrower than the screen put the taps on the wrong side).
struct SearchDiscoveryBar: View {
    @Binding var mood: SearchMood?
    let filterCount: Int
    let surpriseBusy: Bool
    let width: CGFloat
    let openFilters: () -> Void
    let surprise: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // One compact filter button (years, rating) - the sheet holds the rest.
                SearchGlassChip(title: "", icon: "slider.horizontal.3", on: filterCount > 0, badge: filterCount, action: openFilters)
                    .accessibilityLabel(L("فلترة"))
                    .accessibilityIdentifier("search.filters")
                SearchGlassChip(title: L("اختر لي عشوائياً"), icon: "dice.fill", busy: surpriseBusy, action: surprise)
                    .accessibilityIdentifier("search.surprise")
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 20)
                ForEach(SearchMood.allCases, id: \.self) { m in
                    SearchGlassChip(title: m.title, icon: m.icon, on: mood == m) {
                        withAnimation(Motion.snappy) { mood = (mood == m) ? nil : m }
                    }
                    .accessibilityIdentifier("search.mood.\(m.rawValue)")
                }
            }
            .padding(.horizontal, Theme.pad)
            .padding(.vertical, 4)
            .frame(minWidth: max(0, width), alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .glassMorphGroup(spacing: CGFloat(8))
    }
}

/// The filter sheet: release years and the lowest rating. Quality (4K/HDR) and Arabic dubbing / subtitles are not
/// here: the app only learns them from the add-ons after a title is opened.
struct SearchFiltersSheet: View {
    @Binding var refine: SearchRefine
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SearchRefine()

    private static let currentYear = Calendar(identifier: .gregorian).component(.year, from: Date())
    private var years: [Int] { Array(stride(from: Self.currentYear + 1, through: 1950, by: -1)) }
    private let ratings: [Double?] = [nil, 6, 7, 8]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(L("فلترة")).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button(L("مسح")) { draft = SearchRefine() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("search.filters.reset")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("سنة الإصدار")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2)
                HStack(spacing: 10) {
                    yearMenu(L("من"), value: $draft.yearFrom, id: "search.filters.from")
                    yearMenu(L("إلى"), value: $draft.yearTo, id: "search.filters.to")
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("أقل تقييم (IMDb / TMDB)")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2)
                HStack(spacing: 8) {
                    ForEach(Array(ratings.enumerated()), id: \.offset) { i, r in
                        SearchGlassChip(title: r.map { "\(Int($0))+" } ?? L("الكل"), icon: "star.fill", on: draft.minRating == r) {
                            draft.minRating = r
                        }
                        .accessibilityIdentifier("search.filters.rating.\(i)")
                    }
                }
            }
            Text(L("جودة 4K/HDR والدبلجة العربية ما تنعرف إلا بعد ما تفتح العمل، عشان كذا ما هي هنا."))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PrimaryButton(title: L("تم"), icon: "checkmark") {
                var d = draft
                if let a = d.yearFrom, let b = d.yearTo, a > b { d.yearFrom = b; d.yearTo = a }
                refine = d
                dismiss()
            }
            .accessibilityIdentifier("search.filters.done")
        }
        .padding(Theme.pad)
        .padding(.top, 8)
        .onAppear { draft = refine }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .glassSheetBackground(Theme.Site.panel)
    }

    private func yearMenu(_ label: String, value: Binding<Int?>, id: String) -> some View {
        Menu {
            Button(L("أي سنة")) { value.wrappedValue = nil }
            ForEach(years, id: \.self) { y in
                Button(String(y)) { value.wrappedValue = y }
            }
        } label: {
            HStack(spacing: 6) {
                Text(label).foregroundStyle(Theme.text3)
                Text(value.wrappedValue.map { String($0) } ?? L("أي سنة")).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text3)
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .glassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), style: .field) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.Site.surface2)
            }
        }
        .accessibilityIdentifier(id)
    }
}

/// What a sentence was understood as, in one quiet line («أفلام · خيال علمي · تشبه Interstellar · أقل من 120 د»).
enum SearchIntentSummary {
    @MainActor
    static func text(_ i: SearchIntent, reference: MediaItem?, genreNames: [Int: String]) -> String {
        var parts: [String] = []
        if let k = i.kind { parts.append(k == .movie ? L("أفلام") : L("مسلسلات")) }
        for g in i.genres {
            if let id = g.movieID ?? g.tvID, let name = genreNames[id] ?? genreNames[g.tvID ?? id] { parts.append(GenreName.display(name)) }
        }
        if !i.topics.isEmpty { parts.append(contentsOf: i.topics.map(topicName)) }
        if let s = reference?.title ?? i.similarTo { parts.append(L("تشبه %@", s)) }
        if let c = i.cast { parts.append(c) }
        if let m = i.runtimeMax { parts.append(L("أقل من %@ د", String(m))) }
        if let m = i.runtimeMin { parts.append(L("أكثر من %@ د", String(m))) }
        if i.miniseries { parts.append(L("قصيرة")) }
        if let l = i.language { parts.append(languageName(l)) }
        if let r = i.minRating { parts.append("★ " + (RatingFormat.text(r) ?? "") + "+") }
        if i.best { parts.append(L("الأعلى تقييمًا")) }
        switch (i.yearFrom, i.yearTo) {
        case let (a?, b?) where a == b: parts.append(String(a))
        case let (a?, b?): parts.append("\(a)–\(b)")
        case let (a?, nil): parts.append(L("بعد %@", String(a)))
        case let (nil, b?): parts.append(L("قبل %@", String(b)))
        default: break
        }
        if let m = i.mood { parts.append(m.title) }
        return parts.joined(separator: " · ")
    }

    @MainActor
    private static func topicName(_ t: String) -> String {
        switch t {
        case "space": L("فضاء")
        case "alien": L("كائنات فضائية")
        case "zombie": L("زومبي")
        case "time travel": L("سفر عبر الزمن")
        case "artificial intelligence": L("ذكاء اصطناعي")
        case "heist": L("سرقة")
        case "serial killer": L("قاتل متسلسل")
        case "superhero": L("أبطال خارقين")
        case "spy": L("جاسوسية")
        case "detective": L("تحقيق")
        case "anime": L("أنمي")
        default: t
        }
    }

    @MainActor
    private static func languageName(_ code: String) -> String {
        let locale = Locale(identifier: L10n.language == .arabic ? "ar" : "en")
        return locale.localizedString(forLanguageCode: code) ?? code
    }
}

/// «ليش يناسب مزاجك»: the matched genres and the rating, one line.
enum SearchMoodReason {
    @MainActor
    static func text(_ item: MediaItem, mood: SearchMood, genreNames: [Int: String]) -> String? {
        let fit = DiscoverRanker.moodFit(item, mood)
        guard fit.score > 0.15 else { return nil }
        let names = fit.genres.prefix(2).compactMap { genreNames[$0].map(GenreName.display) }
        let rating = item.ratingText
        switch (names.isEmpty, rating) {
        case (false, let r?): return L("%@ وتقييمه %@", names.joined(separator: L(" و")), r)
        case (false, nil): return names.joined(separator: L(" و"))
        case (true, let r?): return L("تقييمه %@", r)
        default: return nil
        }
    }
}

/// A poster with the «ليش يناسب مزاجك» badge on it and the reason under it (top picks only).
struct SearchMoodCard: View {
    let item: MediaItem
    let width: CGFloat
    let reason: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PosterCard(item: item, width: width)
                .overlay(alignment: .top) {
                    if reason != nil {
                        Text(L("ليش يناسب مزاجك"))
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(Theme.red.opacity(0.92), in: Capsule())
                            .padding(.top, 6)
                            .accessibilityHidden(true)
                    }
                }
            if let reason {
                Text(reason)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reason.map { "\(item.title)، \(L("ليش يناسب مزاجك")): \($0)" } ?? item.title)
    }
}
