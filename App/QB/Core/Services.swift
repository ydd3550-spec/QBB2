import Foundation
import QBKit

/// Shared clients. One response cache for the whole app.
enum Services {
    static let cache = ResponseCache(directory: ResponseCache.defaultDirectory("tmdb"))

    /// TMDB key injected into Info.plist at build time (GitHub secret TMDB_API_KEY). Never in code.
    /// UI tests pass the key in the launch environment instead (QB_TMDB_KEY), never printed.
    static let tmdbKey: String = {
        let plist = (Bundle.main.object(forInfoDictionaryKey: "QB_TMDB_KEY") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !plist.isEmpty { return plist }
        return (ProcessInfo.processInfo.environment["QB_TMDB_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    /// UI test switch: behave as if there is no internet (proves the cached launch).
    static let offline = ProcessInfo.processInfo.environment["QB_OFFLINE"] == "1"

    /// Started by the UI tests (-QBUITest). Only used to keep Home's hero on the slide he chose: a slide show that
    /// changes every 7 s rebuilds the hero (cross-fade, logo wipe, progress bar) forever, so the screen never
    /// settles and the test runner's screen reads and screenshots on the slow CI simulator stalled behind it.
    static let uiTest = ProcessInfo.processInfo.arguments.contains("-QBUITest")

    /// Search asks TMDB in both languages and merges (Arabic names and English names both find the title).
    static let searchClients: [AppLanguage: TMDBClient] = [.arabic: tmdb(.arabic), .english: tmdb(.english)]

    static func tmdb(_ language: AppLanguage) -> TMDBClient {
        if offline {
            return TMDBClient(apiKey: tmdbKey.isEmpty ? "offline" : tmdbKey, language: language.tmdb, region: "SA", cache: cache,
                              fetch: { _ in throw TMDBError.offline })
        }
        return TMDBClient(apiKey: tmdbKey, language: language.tmdb, region: "SA", cache: cache)
    }

    /// How old cached data may be before a quiet refresh.
    enum Age {
        static let list: TimeInterval = 30 * 60
        static let details: TimeInterval = 12 * 3600
        static let search: TimeInterval = 6 * 3600
        static let platforms: TimeInterval = 3 * 86_400
    }

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Simple message for an error, in the app language.
    /// Audit 6: reads the unified `AppError`, so TMDB, add-on, subtitle and network failures share one switch.
    static func message(_ error: Error) -> String {
        switch AppError(error) {
        case .missingKey: L("مفتاح البيانات غير موجود في هذه النسخة")
        case .offline: L("ما فيه اتصال بالإنترنت")
        case .badKey: L("مفتاح البيانات غير صالح")
        default: L("صار خطأ في تحميل البيانات")
        }
    }
}
