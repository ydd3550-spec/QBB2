import SwiftUI
import QBKit

/// Audit 10: the search screen's state and its search orchestration (local fuzzy matches, debounce, the Arabic and
/// English TMDB requests, merging and ranking off the main thread, the sentence/AI discovery), moved unchanged out of
/// `SearchView` so the View only draws. The View's `.task(id:)` owns the task: a new keystroke cancels it, and every
/// step below still checks `Task.isCancelled` exactly as before.
@MainActor
final class SearchModel: ObservableObject {
    @Published private(set) var results: [MediaItem] = []
    @Published private(set) var people: [PersonHit] = []
    @Published private(set) var local: [MediaItem] = []
    @Published private(set) var searching = false
    @Published private(set) var error: String?
    @Published private(set) var smart: SmartDiscover.Result?
    @Published private(set) var smartLoading = false

    static let currentYear = Calendar(identifier: .gregorian).component(.year, from: Date())

    /// Runs one search for `q` (two folded letters at least; shorter clears everything).
    /// - Parameters:
    ///   - force: skips the 250 ms debounce (the retry button).
    ///   - refine: the filters chosen on the screen.
    ///   - tmdb: the app's TMDB client; `arabicApp`: the app language is Arabic.
    func search(_ q: String, force: Bool = false, refine: SearchRefine, tmdb: TMDBClient, arabicApp: Bool,
                memory: SearchMemory) async {
        guard SmartSearch.fold(q).count >= 2 else {
            results = []; people = []; local = []; error = nil; searching = false
            smart = nil; smartLoading = false
            return
        }
        searching = true
        memory.pending = q
        // Instant forgiving local matches (off the main thread).
        let pool = memory.snapshot()
        let hits = await Task.detached(priority: .userInitiated) { SmartSearch.fuzzy(q, in: pool, limit: 8) }.value
        guard !Task.isCancelled else { return }
        local = hits
        // Debounce: a new keystroke cancels this task before the request starts.
        if !force {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
        }
        // QBB2-23: the sentence read into filters (off the main thread); a structured one also asks TMDB discover /
        // recommendations, at the same time as the title search below.
        let refineNow = refine
        let year = Self.currentYear
        let intent = await Task.detached(priority: .userInitiated) { refineNow.applied(to: NLSearch.parse(q, year: year)) }.value
        guard !Task.isCancelled else { return }
        if !intent.isStructured { smart = nil }
        smartLoading = intent.isStructured && smart?.intent != intent
        let primary = tmdb
        let arabicApp = arabicApp
        let arabic = Services.searchClients[.arabic] ?? primary
        let english = Services.searchClients[.english] ?? primary
        // Item 21: TMDB matches Arabic letter for letter, so the typed query is also sent cleaned (no harakat,
        // أ إ آ → ا, ى → ي, then ة → ه), each in Arabic (language=ar), next to the English search. Latin text is
        // one spelling, so a Latin query still makes just the two requests it made before.
        let variants = ArabicSearch.queryVariants(q)
        let maxAge = Services.Age.search
        func endpoint(_ text: String) -> Endpoint {
            Endpoint("search/multi", ["query": text, "include_adult": "false", "page": "1"])
        }
        // The discover run is its own task (cancelled with this one) and the two title searches run in a small
        // helper, so no `async let` stays open across the awaits below: the app aborted in the Swift runtime
        // (asyncLet_finish / swift_task_dealloc) when a search was cancelled while one was still open.
        let smartTask = Task { await Self.smartIfNeeded(intent, client: primary, english: english) }
        defer { smartTask.cancel() }
        let arEndpoints = variants.map(endpoint)
        let enEndpoint = endpoint(variants.first ?? q)
        let (arData, enData) = await withTaskCancellationHandler {
            await Self.fetchBoth(arabic, arEndpoints, english, enEndpoint, maxAge: maxAge)
        } onCancel: { smartTask.cancel() }
        guard !Task.isCancelled else { return }
        // QBB2-14: reading the answers (JSON), merging and ranking run off the main thread, as the local matches
        // above already did (the same steps in the same order: the same results).
        let (firstMerged, alt) = await Task.detached(priority: .userInitiated) { () -> ([MediaItem], [String: String]) in
            let arItems = ArabicSearch.merge(arData.compactMap { $0 }.map { (try? TMDBClient.items(from: $0, kind: nil)) ?? [] })
            let enItems = (enData.flatMap { try? TMDBClient.items(from: $0, kind: nil) }) ?? []
            // Each title once: the app language's copy first (titles with no Arabic name show their English one,
            // never French or Korean), then what only the other language found.
            let merged = arabicApp
                ? ArabicSearch.merge([TMDBClient.withEnglishTitles(arItems, english: enItems), enItems])
                : ArabicSearch.merge([enItems, arItems])
            // The other language's names count when ranking (an Arabic query matches the Arabic name of a title
            // listed in English, and the other way round).
            let alt = ArabicSearch.altTitles(arabicApp ? enItems : arItems)
            return (merged, alt)
        }.value
        var merged = firstMerged
        // Arabic letters for a Latin title: one more try with the Latin spelling.
        if merged.count < 3, SmartSearch.hasArabic(q) {
            let le = Endpoint("search/multi", ["query": SmartSearch.latin(q), "include_adult": "false", "page": "1"])
            if let d = try? await primary.data(le, maxAge: Services.Age.search) {
                let before = merged
                let combined = await Task.detached(priority: .userInitiated) { () -> [MediaItem]? in
                    guard let more = try? TMDBClient.items(from: d, kind: nil) else { return nil }
                    return ArabicSearch.merge([before, more.filter { SmartSearch.score(q, item: $0) > 0.5 }])
                }.value
                if let combined { merged = combined }
            }
        }
        let finalMerged = merged
        let (ranked, foundPeople) = await Task.detached(priority: .userInitiated) { () -> ([MediaItem], [PersonHit]) in
            let withArt = finalMerged.filter { $0.posterPath != nil || $0.backdropPath != nil }
            let ranked = SmartSearch.rank(withArt.isEmpty ? finalMerged : withArt, query: q, alt: alt)
            let people = PersonHit.unique((arabicApp ? arData.compactMap { $0 } + [enData].compactMap { $0 }
                                                      : [enData].compactMap { $0 } + arData.compactMap { $0 })
                .map { TMDBClient.people(from: $0) })
            return (ranked, people)
        }.value
        guard !Task.isCancelled else { return }
        let allData = arData.compactMap { $0 } + [enData].compactMap { $0 }
        if allData.isEmpty && merged.isEmpty {
            if results.isEmpty { error = Services.message(TMDBError.offline) }
        } else {
            error = nil
        }
        withAnimation(Motion.quickFade) {
            results = ranked
            people = foundPeople
        }
        memory.index(merged)
        searching = false
        let smartFound = await withTaskCancellationHandler { await smartTask.value } onCancel: { smartTask.cancel() }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.quickFade) {
            smart = smartFound
            smartLoading = false
        }
        if let s = smartFound { memory.index(s.items) }
        // On-device model (iOS 26, Apple Intelligence): fills what the word list missed. A plain title that the
        // search already found is left alone.
        let words = q.split(whereSeparator: { $0.isWhitespace }).count
        guard SearchAI.available, words >= 3 || intent.isStructured else { return }
        let strongTitle = ranked.first.map { SmartSearch.score(q, item: $0) >= 0.88 } ?? false
        guard let hints = await SearchAI.hints(for: q), !Task.isCancelled else { return }
        let improved = refineNow.applied(to: NLSearch.merge(intent, hints: hints))
        guard improved != intent, improved.isStructured, intent.isStructured || !strongTitle else { return }
        let better = await SmartDiscover.run(improved, client: primary, english: english)
        guard !Task.isCancelled, let better, !better.items.isEmpty else { return }
        withAnimation(Motion.quickFade) { smart = better }
        memory.index(better.items)
    }

    nonisolated private static func smartIfNeeded(_ intent: SearchIntent, client: TMDBClient, english: TMDBClient) async -> SmartDiscover.Result? {
        guard intent.isStructured else { return nil }
        return await SmartDiscover.run(intent, client: client, english: english)
    }

    /// The Arabic searches and the English one at the same time; both `async let`s end inside this function.
    nonisolated private static func fetchBoth(_ arabic: TMDBClient, _ arEndpoints: [Endpoint], _ english: TMDBClient,
                                              _ enEndpoint: Endpoint, maxAge: TimeInterval) async -> ([Data?], Data?) {
        async let a = fetchAll(arabic, arEndpoints, maxAge: maxAge)
        async let b = try? english.data(enEndpoint, maxAge: maxAge)
        return await (a, b)
    }

    /// Every endpoint asked at once, answers kept in the endpoints' order (nil for one that failed).
    nonisolated private static func fetchAll(_ client: TMDBClient, _ endpoints: [Endpoint], maxAge: TimeInterval) async -> [Data?] {
        await withTaskGroup(of: (Int, Data?).self) { group in
            for (i, e) in endpoints.enumerated() {
                group.addTask { (i, try? await client.data(e, maxAge: maxAge)) }
            }
            var out = [Data?](repeating: nil, count: endpoints.count)
            for await (i, d) in group { out[i] = d }
            return out
        }
    }
}
