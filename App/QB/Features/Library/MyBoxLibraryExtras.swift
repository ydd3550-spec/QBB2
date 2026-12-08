import SwiftUI
import QBKit

// QBB2-27 (library46): the extras in صندوقي, each hung with one line: the smart collections (item 67) and the new
// episodes coming for series in قائمتك (item 98) under the filter, and the stats sheet - this week's viewing
// (item 70) and the annual goal (item 96) - from a round button in the header.

/// Under the الكل / أفلام / مسلسلات control.
struct MyBoxLibraryExtras: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SmartCollectionsRow()
            UpcomingEpisodesRow()
        }
    }
}

// MARK: - Smart collections (item 67)

struct SmartCollectionsRow: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var store = ExtrasStore.shared
    @ObservedObject private var history = HistoryStore.shared
    @State private var open: String?
    @State private var editing: SmartCollection?

    static func title(_ c: SmartCollection) -> String {
        switch c.id {
        case "evening": return L("أفلام السهرة")
        case "review": return L("للمراجعة")
        case "fav4k": return L("مفضلة 4K")
        default: return c.name
        }
    }

    private var watched: Set<String> { Set(library.items.filter { history.isWatched($0) }.map(\.id)) }

    var body: some View {
        let seen = watched
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L("مجموعاتي"))
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(store.data.collections) { c in
                        let count = c.items(from: library.items, watched: seen).count
                        let on = open == c.id
                        Button {
                            Haptics.tick()
                            withAnimation(Motion.snappy) { open = on ? nil : c.id }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: c.symbol).font(.system(size: 13, weight: .semibold))
                                Text(Self.title(c)).font(.system(size: 13, weight: .bold)).lineLimit(1)
                                Text(verbatim: "\(count)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(on ? Color.white.opacity(0.85) : Theme.text3)
                            }
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(on ? Theme.red : Theme.control2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("mybox.collection.\(c.id)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            if let id = open, let c = store.data.collections.first(where: { $0.id == id }) {
                openCollection(c, watched: seen)
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mybox.collections")
        .sheet(item: $editing) { c in
            CollectionPicker(collectionID: c.id, title: Self.title(c))
                .environmentObject(library)
                .environment(\.layoutDirection, L10n.language.direction)
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.bg)
                .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder
    private func openCollection(_ c: SmartCollection, watched: Set<String>) -> some View {
        let list = c.items(from: library.items, watched: watched)
        VStack(alignment: .leading, spacing: 8) {
            if c.isManual {
                Text(L("اختر بنفسك الأعمال اللي تبيها هنا من قائمتك."))
                    .font(Typo.caption()).foregroundStyle(Theme.text3)
                    .padding(.horizontal, Theme.pad)
            } else {
                Text(L("أفلام أكشن وإثارة ورعب وغموض وجريمة وخيال علمي من قائمتك، تقييمها 6.5 وفوق وما شفتها."))
                    .font(Typo.caption()).foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.pad)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    if c.isManual {
                        Button {
                            Haptics.press()
                            editing = c
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").font(.system(size: 20, weight: .bold))
                                Text(L("أضف من قائمتك")).font(.system(size: 11, weight: .bold)).multilineTextAlignment(.center)
                            }
                            .foregroundStyle(Theme.text)
                            .frame(width: 96, height: 144)
                            .background(Theme.control2, in: RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                        }
                        .buttonStyle(CardPressStyle(haptic: false))
                        .accessibilityIdentifier("mybox.collection.add")
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, it in
                        CardLink(item: it, source: "collection|\(it.id)", identifier: "mybox.collection.item.\(i)") {
                            PosterCard(item: it, width: CGFloat(96))
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .frame(height: CGFloat(144))
            if list.isEmpty && !c.isManual {
                Text(L("ما فيه أفلام تنطبق عليها الشروط في قائمتك الحين."))
                    .font(Typo.caption()).foregroundStyle(Theme.text3)
                    .padding(.horizontal, Theme.pad)
            }
        }
    }
}

/// Picks the titles of a collection he fills himself: every title in قائمتك with a check on the ones in it.
private struct CollectionPicker: View {
    let collectionID: String
    let title: String
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var store = ExtrasStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = store.data.collections.first { $0.id == collectionID }
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.text)
                Spacer()
                Button(L("تم")) { dismiss() }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("collection.done")
            }
            .padding(.horizontal, Theme.pad)
            .frame(height: 60)
            if library.items.isEmpty {
                Text(L("صندوقك فارغ. أضف أعمالًا من صفحة أي عمل."))
                    .font(Typo.secondary()).foregroundStyle(Theme.text3)
                    .padding(Theme.pad)
                Spacer()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(library.items.enumerated()), id: \.element.id) { i, it in
                            let inside = c?.contains(it.id) ?? false
                            Button {
                                Haptics.tick()
                                store.update(now: true) { d in
                                    if let k = d.collections.firstIndex(where: { $0.id == collectionID }) { d.collections[k].toggle(it.id) }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    PosterCard(item: it, width: CGFloat(44))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(it.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                        if let y = it.year { Text(verbatim: y).font(Typo.caption()).foregroundStyle(Theme.text3) }
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: inside ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(inside ? Theme.red : Theme.text3)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(FlatPressStyle())
                            .accessibilityIdentifier("collection.pick.\(i)")
                            .accessibilityAddTraits(inside ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
    }
}

// MARK: - New episodes coming (item 98)

/// Series in قائمتك with a next episode announced on TMDB: soonest first, with the day in Arabic and how long is left.
struct UpcomingEpisodesRow: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var app: AppState
    struct Row: Identifiable {
        var id: String { item.id }
        let item: MediaItem
        let next: NextEpisode
        let days: Int
    }

    @State private var rows: [Row] = []

    private var seriesIDs: [Int] { library.items.filter { $0.kind == .tv }.prefix(25).map(\.tmdbID) }

    static func countdown(_ days: Int) -> String {
        switch days {
        case 0: return L("تنزل اليوم")
        case 1: return L("تنزل بكرة")
        case 2: return L("بعد يومين")
        case 3...10: return L("بعد %@ أيام", "\(days)")
        default: return L("بعد %@ يوم", "\(days)")
        }
    }

    var body: some View {
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: Theme.headerGap) {
                    SectionHeader(title: L("الحلقات الجاية"), count: rows.count)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                CardLink(item: r.item, source: "upcoming|\(r.item.id)", identifier: "mybox.upcoming.\(i)") {
                                    HStack(spacing: 10) {
                                        PosterCard(item: r.item, width: CGFloat(60))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(r.item.title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                                            Text(L("م%@ ح%@", "\(r.next.season)", "\(r.next.episode)"))
                                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
                                            Text(Self.countdown(r.days))
                                                .font(.system(size: 11, weight: .heavy))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 8)
                                                .frame(height: 20)
                                                .background(r.days <= 1 ? Theme.red : Theme.control2, in: Capsule())
                                            if let day = Format.longDate(r.next.airDate) {
                                                Text(day).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text3)
                                            }
                                        }
                                        .frame(width: 140, alignment: .leading)
                                    }
                                    .padding(10)
                                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                                }
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: CGFloat(112))
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("mybox.upcomingRow")
            }
        }
        .task(id: seriesIDs) { await load() }
    }

    private func load() async {
        let tmdb = app.tmdb
        let items = library.items.filter { $0.kind == .tv }.prefix(25)
        var out: [Row] = []
        for it in items {
            guard !Task.isCancelled else { return }
            let e = tmdb.detailsEndpoint(.tv, it.tmdbID)
            let data: Data?
            if let c = tmdb.cachedData(e), Date().timeIntervalSince(c.date) < Services.Age.details {
                data = c.data
            } else {
                data = try? await tmdb.data(e, maxAge: Services.Age.details)
            }
            guard let data, let next = NextEpisode.parse(data), let days = next.daysLeft(), days >= 0 else { continue }
            out.append(Row(item: it, next: next, days: days))
        }
        out.sort { $0.days == $1.days ? $0.item.title < $1.item.title : $0.days < $1.days }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.reveal) { rows = out }
    }
}

// MARK: - Stats (items 70 and 96)

/// The round chart button in صندوقي's header; opens the stats sheet.
struct StatsHeaderButton: View {
    @EnvironmentObject private var app: AppState
    @State private var showing = false

    var body: some View {
        Button {
            Haptics.tick()
            showing = true
        } label: { HeaderCircleIcon(systemName: "chart.bar") }
        .buttonStyle(JellyPressStyle(haptic: false))
        .accessibilityLabel(L("إحصائياتك"))
        .accessibilityIdentifier("mybox.stats")
        .sheet(isPresented: $showing) {
            WeeklyStatsCard(genreNames: app.genreNames)
                .environment(\.layoutDirection, L10n.language.direction)
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.bg)
                .preferredColorScheme(.dark)
        }
    }
}

/// This week's viewing (hours, a bar per day, the genre he watched most) and the annual goal with its badges.
struct WeeklyStatsCard: View {
    let genreNames: [Int: String]
    @ObservedObject private var store = ExtrasStore.shared
    @ObservedObject private var history = HistoryStore.shared
    @Environment(\.dismiss) private var dismiss

    private var year: Int { Calendar.current.component(.year, from: Date()) }

    static func hours(_ seconds: Double) -> String {
        if seconds < 3600 { return L("%@ د", "\(Int((seconds / 60).rounded()))") }
        return L("%@ ساعة", String(format: "%.1f", seconds / 3600))
    }

    var body: some View {
        let week = store.watchLog.week()
        VStack(spacing: 0) {
            HStack {
                Text(L("إحصائياتك")).font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.text)
                Spacer()
                CircleButton(icon: "xmark", size: 32, solid: true) { dismiss() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("stats.close")
            }
            .padding(.horizontal, Theme.pad)
            .frame(height: 64)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    weekCard(week)
                    goalCard
                }
                .padding(.horizontal, Theme.pad)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .screenID("stats.sheet")
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
    }

    private func weekCard(_ week: WatchTimeLog.Week) -> some View {
        let top = max(week.perDay.max() ?? 0, 1)
        return card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("هالأسبوع")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text3)
                Text(Self.hours(week.seconds))
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("stats.weekHours")
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Array(week.perDay.enumerated()), id: \.offset) { i, s in
                        VStack(spacing: 4) {
                            Capsule()
                                .fill(i == week.perDay.count - 1 ? Theme.red : Color.white.opacity(0.22))
                                .frame(height: max(CGFloat(4), CGFloat(70) * CGFloat(s / top)))
                            Text(i == week.perDay.count - 1 ? L("اليوم") : " ")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.text3)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 86, alignment: .bottom)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(Theme.red)
                    if let g = week.favoriteGenre, let name = genreNames[g] {
                        Text(L("تصنيفك المفضل: %@", GenreName.display(name)))
                    } else {
                        Text(L("شغّل شي هالأسبوع وبنعرف تصنيفك المفضل"))
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.week")
    }

    @ViewBuilder
    private var goalCard: some View {
        let goal: AnnualGoal? = store.data.goal.flatMap { g -> AnnualGoal? in g.year == year ? g : nil }
        card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("تحدي %@", "\(year)")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text3)
                if let goal {
                    let done = AnnualGoal.count(history.history, year: year)
                    let reached = goal.reached(done: done)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "\(done)").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.text)
                        Text(L("من %@ فيلم وحلقة", "\(goal.target)")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
                        Spacer(minLength: 0)
                        stepButton("minus", id: "stats.goal.minus") { changeTarget(-5) }
                        stepButton("plus", id: "stats.goal.plus") { changeTarget(5) }
                    }
                    .accessibilityIdentifier("stats.goal")
                    DrawBar(fraction: goal.fraction(done: done), color: Theme.red, height: 6)
                    HStack(spacing: 10) {
                        ForEach(AnnualGoal.milestones, id: \.self) { m in
                            let on = reached.contains(m)
                            VStack(spacing: 4) {
                                Image(systemName: m == 100 ? "trophy.fill" : "medal.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(on ? Color.white : Theme.text3)
                                    .frame(width: 40, height: 40)
                                    .background(on ? Theme.red : Theme.control2, in: Circle())
                                    .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                                Text(verbatim: "\(m)%").font(.system(size: 11, weight: .bold)).foregroundStyle(on ? Theme.text : Theme.text3)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("stats.badge.\(m)")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                } else {
                    Text(L("حط لنفسك عدد أفلام وحلقات تبي تخلصها هالسنة، وكل ما وصلت ربع الطريق تاخذ وسام."))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Haptics.success()
                        store.update(now: true) { $0.goal = AnnualGoal(year: year, target: 50) }
                    } label: {
                        Text(L("ابدأ التحدي (50)"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Theme.red, in: Capsule())
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("stats.goal.start")
                }
            }
        }
    }

    private func stepButton(_ icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(Theme.control2, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle())
        .accessibilityIdentifier(id)
    }

    private func changeTarget(_ by: Int) {
        let y = year
        store.update { d in
            let current: Int = d.goal.flatMap { g -> Int? in g.year == y ? g.target : nil } ?? 50
            d.goal = AnnualGoal(year: y, target: min(1000, max(5, current + by)))
        }
    }
}
