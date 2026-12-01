import SwiftUI

/// App language. Arabic first; English from Settings.
enum AppLanguage: String, CaseIterable, Identifiable {
    case arabic = "ar"
    case english = "en"

    var id: String { rawValue }
    var nativeName: String { self == .arabic ? "العربية" : "English" }
    var direction: LayoutDirection { self == .arabic ? .rightToLeft : .leftToRight }
    var locale: Locale { Locale(identifier: self == .arabic ? "ar" : "en") }
    /// TMDB language code
    var tmdb: String { self == .arabic ? "ar-SA" : "en-US" }
}

/// Keys are the Arabic text itself, so a missing translation still shows correct Arabic.
/// scripts/gen-strings.py builds ar.lproj and en.lproj from every L(...) call and fails on a missing English entry.
enum L10n {
    nonisolated(unsafe) private static var bundle: Bundle = .main
    nonisolated(unsafe) private(set) static var language: AppLanguage = .arabic

    static func set(_ lang: AppLanguage) {
        language = lang
        if let path = Bundle.main.path(forResource: lang.rawValue, ofType: "lproj"), let b = Bundle(path: path) {
            bundle = b
        } else {
            bundle = .main
        }
    }

    static func string(_ key: String) -> String {
        let s = bundle.localizedString(forKey: key, value: key, table: "Localizable")
        return s.isEmpty ? key : s
    }
}

func L(_ key: String) -> String { L10n.string(key) }

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L10n.string(key), locale: L10n.language.locale, arguments: args)
}
