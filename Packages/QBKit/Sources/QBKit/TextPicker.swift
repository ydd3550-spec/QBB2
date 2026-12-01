import Foundation

/// One translation of a title's text.
public struct TextVariant: Hashable, Sendable {
    public let language: String   // "ar"
    public let region: String     // "SA"
    public let title: String
    public let overview: String
    public init(language: String, region: String, title: String, overview: String) {
        self.language = language.lowercased(); self.region = region.uppercased(); self.title = title; self.overview = overview
    }
}

/// Picks the best story and title for the app language.
/// Arabic: ar-SA, then any Arabic, then the main response, then en-US, then any English, then the original language.
/// Never returns English when an Arabic text exists.
public enum TextPicker {
    public struct Picked: Equatable, Sendable {
        public let text: String
        public let language: String
    }

    public static func overview(primary: String, primaryLanguage: String, variants: [TextVariant],
                                language: String, region: String, originalLanguage: String?) -> Picked {
        pick(primary: primary, primaryLanguage: primaryLanguage, variants: variants, language: language,
             region: region, originalLanguage: originalLanguage, field: \.overview)
    }

    public static func title(primary: String, primaryLanguage: String, variants: [TextVariant],
                             language: String, region: String, originalLanguage: String?) -> Picked {
        pick(primary: primary, primaryLanguage: primaryLanguage, variants: variants, language: language,
             region: region, originalLanguage: originalLanguage, field: \.title)
    }

    static func pick(primary: String, primaryLanguage: String, variants: [TextVariant], language: String,
                     region: String, originalLanguage: String?, field: KeyPath<TextVariant, String>) -> Picked {
        let lang = language.lowercased(), reg = region.uppercased()
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        func first(_ match: (TextVariant) -> Bool) -> Picked? {
            for v in variants where match(v) {
                let t = clean(v[keyPath: field])
                if !t.isEmpty { return Picked(text: t, language: v.language) }
            }
            return nil
        }
        if let p = first({ $0.language == lang && $0.region == reg }) { return p }
        if let p = first({ $0.language == lang }) { return p }
        let main = clean(primary)
        // The main response is in the requested language, but TMDB fills an untranslated title with the
        // original one; that still beats English for titles, and for stories an empty text is skipped.
        if !main.isEmpty { return Picked(text: main, language: primaryLanguage.lowercased()) }
        if let p = first({ $0.language == "en" && $0.region == "US" }) { return p }
        if let p = first({ $0.language == "en" }) { return p }
        if let o = originalLanguage?.lowercased(), let p = first({ $0.language == o }) { return p }
        if let p = first({ _ in true }) { return p }
        return Picked(text: "", language: lang)
    }

    /// Right-to-left scripts.
    public static func isRTL(_ language: String) -> Bool {
        ["ar", "fa", "he", "ur"].contains(language.lowercased())
    }
}
