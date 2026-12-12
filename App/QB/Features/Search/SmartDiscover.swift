import Foundation
import QBKit

/// QBB2-23: turns a parsed sentence (SearchIntent) into TMDB results: keyword / person / reference-title lookups,
/// discover/movie|tv, and the reference title's recommendations. Everything here runs off the main thread (plain
/// async functions of a non-isolated type; the network and JSON reading happen inside TMDBClient) and honours
/// cancellation between steps. Lookups are remembered for the session.
enum SmartDiscover {
    struct Result: Sendable, Equatable {
        let intent: SearchIntent
        /// Unranked pool (ranking depends on the mood, done by the view's caller).
        let items: [MediaItem]
        let reference: MediaItem?
        let similar: [MediaItem]
    }

    private static let cache = LookupCache()

    /// Smart results for a sentence, or nil when cancelled / nothing could be asked.
    static func run(_ intent: SearchIntent, client: TMDBClient, english: TMDBClient) async -> Result? {
        if let hit = await cache.result(intent) { return hit }
        var intent = intent
        // Leftover words in a structured sentence may be an actor («افلام توم كروز»).
        if intent.cast == nil, intent.similarTo == nil, intent.rest.count >= 3, intent.isStructured {
            if await personID(intent.rest, english: english) != nil { intent.cast = intent.rest }
        }
        var r = ResolvedIntent()
        let asked = intent
        async let kw = keywordIDs(asked.topics, english: english)
        async let ref = reference(asked.similarTo, english: english, client: client)
        async let cast = castIDs(asked.cast, english: english)
        let (keywords, reference, castIDs) = await (kw, ref, cast)
        guard !Task.isCancelled else { return nil }
        r.keywordIDs = keywords
        r.castIDs = castIDs
        var similar: [MediaItem] = []
        if let reference {
            r.reference = reference.item
            r.referenceKeywordIDs = reference.keywords
            similar = reference.recommendations
        }
        // A name that is nobody and a title that was not found: nothing sensible to ask.
        if intent.similarTo != nil && reference == nil && intent.signalCount <= 1 && intent.kind == nil { return nil }
        if intent.cast != nil && castIDs.isEmpty && intent.signalCount <= 1 { return nil }

        let kinds = DiscoverPlan.kinds(intent, reference: reference?.item)
        var lists = await discover(intent, kinds: kinds, resolved: r, client: client)
        guard !Task.isCancelled else { return nil }
        // Too narrow with keywords (TMDB tags are patchy): once more without them.
        if lists.reduce(0, { $0 + $1.count }) < 4, !(r.keywordIDs.isEmpty && r.referenceKeywordIDs.isEmpty) {
            var loose = r
            loose.keywordIDs = []
            loose.referenceKeywordIDs = []
            let more = await discover(intent, kinds: kinds, resolved: loose, client: client)
            guard !Task.isCancelled else { return nil }
            lists = zip(lists, more).map { ArabicSearch.merge([$0, $1]) }
        }
        var pool = DiscoverPlan.interleave(lists)
        if let refItem = reference?.item {
            // Recommendations are not filtered by TMDB: keep the ones the list data can vouch for. With a runtime
            // bound they only lift the discover titles they share (their runtime is unknown here).
            var check = intent
            if check.kind == nil { check.kind = refItem.kind }
            let fitting = similar.filter { DiscoverPlan.accepts($0, check) }
            if intent.runtimeMin == nil && intent.runtimeMax == nil && !intent.miniseries {
                pool = ArabicSearch.merge([fitting, pool])
            }
            pool = pool.filter { $0.id != refItem.id }
        }
        let result = Result(intent: intent, items: pool, reference: reference?.item, similar: similar)
        await cache.store(intent, result)
        return result
    }

    /// The mood's own list (empty query): both types, mood genres, decent ratings, the hand filters applied.
    static func moodPicks(_ mood: SearchMood, refine: SearchRefine, client: TMDBClient, english: TMDBClient) async -> [MediaItem] {
        var intent = refine.applied(to: SearchIntent())
        if intent.minRating == nil { intent.minRating = 6.5 }
        var r = ResolvedIntent()
        if let topic = mood.topic { r.keywordIDs = await keywordIDs([topic], english: english) }
        guard !Task.isCancelled else { return [] }
        let lists = await discover(intent, kinds: [.movie, .tv], resolved: r, client: client, mood: mood)
        return DiscoverPlan.interleave(lists)
    }

    // MARK: steps

    private static func discover(_ intent: SearchIntent, kinds: [MediaKind], resolved r: ResolvedIntent,
                                 client: TMDBClient, mood: SearchMood? = nil) async -> [[MediaItem]] {
        await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (i, kind) in kinds.enumerated() {
                let e = DiscoverPlan.endpoint(intent, kind: kind, resolved: r, mood: mood)
                group.addTask { (i, (await QBLog.attempt("search", "client.items", { try await client.items(e, kind: kind, maxAge: Services.Age.search) })) ?? []) }
            }
            var out = [[MediaItem]](repeating: [], count: kinds.count)
            for await (i, items) in group { out[i] = items }
            return out
        }
    }

    private static func keywordIDs(_ topics: [String], english: TMDBClient) async -> [Int] {
        var ids: [Int] = []
        for t in topics.prefix(3) {
            if Task.isCancelled { break }
            if let known = await cache.keyword(t) { if known > 0 { ids.append(known) }; continue }
            let e = Endpoint("search/keyword", ["query": t, "page": "1"])
            guard let d = try? await english.data(e, maxAge: Services.Age.platforms) else { continue }
            let id = DiscoverPlan.keywordID(from: d, matching: t)
            await cache.storeKeyword(t, id ?? 0)
            if let id { ids.append(id) }
        }
        return ids
    }

    private static func personID(_ name: String, english: TMDBClient) async -> Int? {
        let key = SmartSearch.fold(name)
        if let known = await cache.person(key) { return known > 0 ? known : nil }
        let e = Endpoint("search/person", ["query": name, "include_adult": "false", "page": "1"])
        guard let d = try? await english.data(e, maxAge: Services.Age.search) else { return nil }
        let people = TMDBClient.people(from: d)
        let best = people.first { SmartSearch.score(name, title: $0.name) >= 0.8 }
        await cache.storePerson(key, best?.id ?? 0)
        return best?.id
    }

    private static func castIDs(_ name: String?, english: TMDBClient) async -> [Int] {
        guard let name, !name.isEmpty, let id = await personID(name, english: english) else { return [] }
        return [id]
    }

    struct Reference: Sendable {
        let item: MediaItem
        let keywords: [Int]
        let recommendations: [MediaItem]
    }

    /// The title a sentence compares to: searched in English and in the app language, closest spelling wins.
    private static func reference(_ name: String?, english: TMDBClient, client: TMDBClient) async -> Reference? {
        guard let name, SmartSearch.fold(name).count >= 2 else { return nil }
        let key = SmartSearch.fold(name)
        if let known = await cache.reference(key) { return known }
        async let a = search(english, name)
        async let b = search(client, ArabicSearch.queryVariants(name).first ?? name)
        let (en, local) = await (a, b)
        guard !Task.isCancelled, let best = DiscoverPlan.bestTitle(name, in: ArabicSearch.merge([en, local])) else { return nil }
        let item = local.first { $0.id == best.id } ?? best
        async let kw = referenceKeywords(item, english: english)
        async let recs = recommendations(item, client: client)
        let (keywords, recommendations) = await (kw, recs)
        let ref = Reference(item: item, keywords: keywords, recommendations: recommendations)
        await cache.storeReference(key, ref)
        return ref
    }
}

extension SmartDiscover {
    fileprivate static func search(_ c: TMDBClient, _ text: String) async -> [MediaItem] {
        let e = Endpoint("search/multi", ["query": text, "include_adult": "false", "page": "1"])
        guard let d = try? await c.data(e, maxAge: Services.Age.search) else { return [] }
        return (try? TMDBClient.items(from: d, kind: nil)) ?? []
    }

    fileprivate static func referenceKeywords(_ item: MediaItem, english: TMDBClient) async -> [Int] {
        let e = Endpoint("\(item.kind.rawValue)/\(item.tmdbID)/keywords")
        guard let d = try? await english.data(e, maxAge: Services.Age.details) else { return [] }
        return DiscoverPlan.keywordIDs(from: d)
    }

    fileprivate static func recommendations(_ item: MediaItem, client: TMDBClient) async -> [MediaItem] {
        (try? await client.items(client.recommendationsEndpoint(item), kind: item.kind, maxAge: Services.Age.list)) ?? []
    }
}

/// Session memory of lookups and results (bounded).
private actor LookupCache {
    private var keywords: [String: Int] = [:]
    private var people: [String: Int] = [:]
    private var references: [String: SmartDiscover.Reference] = [:]
    private var results: [SearchIntent: SmartDiscover.Result] = [:]
    private var order: [SearchIntent] = []

    func keyword(_ k: String) -> Int? { keywords[k] }
    func storeKeyword(_ k: String, _ id: Int) { keywords[k] = id }
    func person(_ k: String) -> Int? { people[k] }
    func storePerson(_ k: String, _ id: Int) { if people.count > 200 { people = [:] }; people[k] = id }
    func reference(_ k: String) -> SmartDiscover.Reference? { references[k] }
    func storeReference(_ k: String, _ r: SmartDiscover.Reference) { if references.count > 60 { references = [:] }; references[k] = r }
    func result(_ i: SearchIntent) -> SmartDiscover.Result? { results[i] }
    func store(_ i: SearchIntent, _ r: SmartDiscover.Result) {
        if results[i] == nil { order.append(i) }
        results[i] = r
        while order.count > 30 { results[order.removeFirst()] = nil }
    }
}
