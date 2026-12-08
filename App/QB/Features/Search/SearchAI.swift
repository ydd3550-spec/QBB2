import Foundation
import QBKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// QBB2-23: Apple's on-device model (iOS 26 FoundationModels, Apple Intelligence) reads a search sentence into the
/// same filters the word parser uses, with guided generation. Only on the phone - no network AI, no keys. When the
/// model is not there (older phone, Apple Intelligence off, language not supported) or slower than 2.5 s, it is
/// silently skipped and the word parser's reading stands alone. Answers are remembered for the session.
enum SearchAI {
    /// True when the system model can answer right now.
    static var available: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    private static let memo = HintMemo()

    /// The model's reading of a query, or nil (not available, failed, timed out, cancelled).
    static func hints(for query: String) async -> SearchHints? {
        #if canImport(FoundationModels)
        guard available else { return nil }
        let key = SmartSearch.fold(query)
        if let known = await memo.get(key) { return known.value }
        let answer: SearchHints? = await withTaskGroup(of: SearchHints?.self) { group in
            group.addTask { await ask(query) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                return nil
            }
            let first: SearchHints? = (await group.next()) ?? nil
            group.cancelAll()
            return first
        }
        if !Task.isCancelled { await memo.put(key, answer) }
        return answer
        #else
        return nil
        #endif
    }

    #if canImport(FoundationModels)
    private static let instructions = """
    You turn a movie or TV search request (Arabic or English) into filters. Only fill what the request says; \
    leave text fields empty and numbers 0 when not said. Genres are English TMDB genre names. Topics are short \
    English TMDB keywords such as space, time travel, heist. Runtime is in minutes ("أقل من ساعتين" means maxMinutes \
    120). Language is the ISO 639-1 code of the original language asked for.
    """

    private static func ask(_ query: String) async -> SearchHints? {
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: query, generating: QBSearchFilters.self)
            let f = response.content
            var h = SearchHints()
            h.kind = f.kind
            h.genres = f.genres
            h.topics = f.topics
            h.similarTo = f.similarTo
            h.maxMinutes = f.maxMinutes
            h.minMinutes = f.minMinutes
            h.actor = f.actor
            h.language = f.language
            h.minRating = f.minRating
            h.fromYear = f.fromYear
            h.toYear = f.toYear
            return h
        } catch {
            return nil
        }
    }
    #endif
}

#if canImport(FoundationModels)
/// The filters the model fills (guided generation).
@Generable
struct QBSearchFilters {
    @Guide(description: "\"movie\" or \"tv\" when the request says films or series, else empty")
    var kind: String
    @Guide(description: "English TMDB genre names asked for, for example Science Fiction, Mystery, Action, Comedy")
    var genres: [String]
    @Guide(description: "Short English keywords for the subject, for example space, time travel, heist; empty if none")
    var topics: [String]
    @Guide(description: "The title the user wants something similar to, as written, else empty")
    var similarTo: String
    @Guide(description: "Longest runtime in minutes, 0 if not said")
    var maxMinutes: Int
    @Guide(description: "Shortest runtime in minutes, 0 if not said")
    var minMinutes: Int
    @Guide(description: "Actor or actress name asked for, else empty")
    var actor: String
    @Guide(description: "ISO 639-1 code of the original language asked for (ar, en, ko, ja, tr, hi, es, fr), else empty")
    var language: String
    @Guide(description: "Lowest rating out of 10 asked for, 0 if not said")
    var minRating: Double
    @Guide(description: "Earliest release year asked for, 0 if not said")
    var fromYear: Int
    @Guide(description: "Latest release year asked for, 0 if not said")
    var toYear: Int
}
#endif

/// Session memory of the model's answers (nil answers too, so a failing query is not asked again).
private actor HintMemo {
    struct Entry { let value: SearchHints? }
    private var store: [String: Entry] = [:]
    func get(_ k: String) -> Entry? { store[k] }
    func put(_ k: String, _ v: SearchHints?) {
        if store.count > 100 { store = [:] }
        store[k] = Entry(value: v)
    }
}
