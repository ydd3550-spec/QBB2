import Foundation
import QBKit

/// Shared clients. One response cache for the whole app.
enum Services {
    static let cache = ResponseCache(directory: ResponseCache.defaultDirectory("tmdb"))

    /// TMDB key injected into Info.plist at build time (GitHub secret TMDB_API_KEY). Never in code.
    static let tmdbKey: String = {
        (Bundle.main.object(forInfoDictionaryKey: "QB_TMDB_KEY") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    static func tmdb(_ language: AppLanguage) -> TMDBClient {
        TMDBClient(apiKey: tmdbKey, language: language.tmdb, region: "SA", cache: cache)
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
    static func message(_ error: Error) -> String {
        switch error as? TMDBError {
        case .some(.missingKey): L("مفتاح البيانات غير موجود في هذه النسخة")
        case .some(.offline): L("ما فيه اتصال بالإنترنت")
        case .some(.http(401)): L("مفتاح البيانات غير صالح")
        default: L("صار خطأ في تحميل البيانات")
        }
    }
}
