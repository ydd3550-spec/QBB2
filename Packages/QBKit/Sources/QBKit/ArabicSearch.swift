import Foundation

/// Arabic search queries for TMDB (item 21). TMDB matches Arabic titles letter for letter, so "الأخوة" with a
/// hamza and "الاخوة" without one, or a name typed with harakat, found different things or nothing. A query is
/// sent as written plus its cleaned spellings (in Arabic, `language=ar`), and the English search too; the lists
/// are merged with every title kept once.
public enum ArabicSearch {
    /// Harakat (fatha, damma, kasra, tanween, shadda, sukun, …), the dagger alef and tatweel removed.
    public static func stripTashkeel(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { u in
            !((0x064B...0x065F).contains(u.value) || u.value == 0x0670 || u.value == 0x0640
              || (0x06D6...0x06ED).contains(u.value))
        }))
    }

    /// No harakat, alef forms unified (أ إ آ ٱ → ا), ى → ي; with `taMarbuta` also ة → ه. Spaces collapsed.
    public static func normalize(_ s: String, taMarbuta: Bool = false) -> String {
        var t = stripTashkeel(s)
        var pairs: [(String, String)] = [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ٱ", "ا"), ("ى", "ي")]
        if taMarbuta { pairs.append(("ة", "ه")) }
        for (a, b) in pairs { t = t.replacingOccurrences(of: a, with: b) }
        return t.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The spellings to send for one query: as typed first, then each different cleaned form. Latin queries are
    /// sent once, as typed. At most `limit` (3 by default) so one keystroke never fans out to many requests.
    public static func queryVariants(_ q: String, limit: Int = 3) -> [String] {
        let typed = q.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !typed.isEmpty else { return [] }
        guard SmartSearch.hasArabic(typed) else { return [typed] }
        var out: [String] = []
        for v in [typed, stripTashkeel(typed).split(whereSeparator: { $0.isWhitespace }).joined(separator: " "),
                  normalize(typed), normalize(typed, taMarbuta: true)]
        where !v.isEmpty && !out.contains(v) {
            out.append(v)
        }
        return Array(out.prefix(max(1, limit)))
    }

    /// Lists merged in order, each title once (same kind and TMDB id), the first copy kept.
    public static func merge(_ lists: [[MediaItem]]) -> [MediaItem] {
        var seen = Set<String>()
        var out: [MediaItem] = []
        for list in lists {
            for item in list where seen.insert(item.id).inserted { out.append(item) }
        }
        return out
    }

    /// Each title's name from another-language list (id → title), for ranking an Arabic query against Arabic
    /// names while the list shows English ones.
    public static func altTitles(_ items: [MediaItem]) -> [String: String] {
        var map: [String: String] = [:]
        for i in items where !i.title.isEmpty && map[i.id] == nil { map[i.id] = i.title }
        return map
    }
}
