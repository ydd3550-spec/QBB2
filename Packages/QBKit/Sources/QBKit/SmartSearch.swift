import Foundation

/// Search that forgives: Arabic letter variants, missing diacritics, small typos, and the same name written
/// in Arabic or Latin letters ("ارطغرل" finds "Ertugrul", "بريكنج باد" finds "Breaking Bad").
public enum SmartSearch {
    /// Lowercase, no diacritics, Arabic letter variants unified (أ إ آ → ا، ة → ه، ى → ي), tatweel removed,
    /// punctuation turned into spaces, spaces collapsed.
    public static func fold(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        for (a, b) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ة", "ه"), ("ى", "ي"), ("ـ", ""), ("ؤ", "و"), ("ئ", "ي")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        // Arabic harakat that survive folding on some platforms; Eastern Arabic and Persian digits become 0-9.
        t = String(t.unicodeScalars.compactMap { u -> Character? in
            if (0x064B...0x065F).contains(u.value) || u.value == 0x0670 { return nil }
            if (0x0660...0x0669).contains(u.value) { return Character(String(u.value - 0x0660)) }
            if (0x06F0...0x06F9).contains(u.value) { return Character(String(u.value - 0x06F0)) }
            return Character(u)
        })
        let cleaned = t.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    public static func hasArabic(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    private static let arabicToLatin: [Character: String] = [
        "ا": "a", "ب": "b", "ت": "t", "ث": "th", "ج": "j", "ح": "h", "خ": "kh", "د": "d", "ذ": "dh",
        "ر": "r", "ز": "z", "س": "s", "ش": "sh", "ص": "s", "ض": "d", "ط": "t", "ظ": "z", "ع": "a",
        "غ": "gh", "ف": "f", "ق": "q", "ك": "k", "ل": "l", "م": "m", "ن": "n", "ه": "h", "و": "o",
        "ي": "i", "ء": "", "پ": "p", "چ": "ch", "گ": "g", "ڤ": "v"
    ]

    /// Arabic letters written in Latin (a readable guess, used for a second network try).
    public static func latin(_ s: String) -> String {
        var out = ""
        for ch in fold(s) {
            if let m = arabicToLatin[ch] { out += m } else { out.append(ch) }
        }
        return out
    }

    /// Consonant skeleton shared by both scripts: Latin form, digraphs simplified, vowels and
    /// vowel-letters (w, y, h at word end) removed, doubles collapsed. Spaces removed.
    public static func skeleton(_ s: String) -> String {
        var t = latin(s)
        for (a, b) in [("ph", "f"), ("ck", "k"), ("gh", "g"), ("kh", "k"), ("th", "t"), ("dh", "d"), ("sh", "s"),
                       ("ch", "s"), ("x", "ks"), ("q", "k"), ("c", "k"), ("v", "f"), ("p", "b"), ("j", "g"), ("z", "s")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        var out: [Character] = []
        for ch in t where !"aeiouwy ".contains(ch) {
            if out.last != ch { out.append(ch) }
        }
        return String(out)
    }

    /// Edit distance (insert, delete, replace, swap of neighbours).
    public static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[x.count][y.count]
    }

    /// Typos allowed for a query of this length.
    public static func allowedTypos(_ length: Int) -> Int {
        length < 4 ? 0 : (length < 8 ? 1 : 2)
    }

    /// Drops the Arabic article "ال" from the start of each word ("الهيبة" ≈ "هيبة").
    public static func withoutArticle(_ s: String) -> String {
        s.split(separator: " ").map { w -> String in
            w.hasPrefix("ال") && w.count > 3 ? String(w.dropFirst(2)) : String(w)
        }.joined(separator: " ")
    }

    /// How well a title answers a query, 0 (no) to 1 (exact). Tried with and without "ال".
    public static func score(_ query: String, title: String) -> Double {
        let direct = rawScore(fold(query), fold(title))
        if direct >= 0.9 { return direct }
        let bare = rawScore(withoutArticle(fold(query)), withoutArticle(fold(title)))
        return max(direct, bare * 0.98)
    }

    private static func rawScore(_ q: String, _ t: String) -> Double {
        guard q.count >= 2, !t.isEmpty else { return 0 }
        if t == q { return 1 }
        if t.hasPrefix(q) { return 0.9 }
        let words = t.split(separator: " ").map(String.init)
        if words.contains(where: { $0.hasPrefix(q) }) { return 0.82 }
        if t.contains(q) { return 0.78 }
        let qs = skeleton(q), ts = skeleton(t)
        if qs.count >= 3 {
            if qs == ts { return 0.74 }
            if ts.hasPrefix(qs) { return 0.7 }
            if qs.count >= 4 && ts.contains(qs) { return 0.66 }
        }
        let allowed = allowedTypos(q.count)
        if allowed > 0 {
            let whole = distance(q, t)
            if whole <= allowed { return 0.64 - Double(whole) * 0.04 }
            let head = String(t.prefix(q.count))
            let dh = distance(q, head)
            if dh <= allowed { return 0.6 - Double(dh) * 0.04 }
            for w in words where w.count >= 3 {
                let dw = distance(q, w)
                if dw <= allowed { return 0.56 - Double(dw) * 0.04 }
            }
        }
        if qs.count >= 4 {
            let ds = distance(qs, String(ts.prefix(qs.count)))
            if ds <= 1 { return 0.52 }
        }
        return 0
    }

    /// Best score across a title's names.
    public static func score(_ query: String, item: MediaItem) -> Double {
        max(score(query, title: item.title), score(query, title: item.originalTitle))
    }

    /// Strong matches first, keeping the source order (TMDB relevance) inside each tier. `alt` gives each title's
    /// name in the other language (QBB2-10: an Arabic query in the English app is matched to the Arabic names too).
    public static func rank(_ items: [MediaItem], query: String, alt: [String: String] = [:]) -> [MediaItem] {
        func tier(_ i: MediaItem) -> Int {
            let s = max(score(query, item: i), alt[i.id].map { score(query, title: $0) } ?? 0)
            return s >= 0.88 ? 3 : (s >= 0.74 ? 2 : (s > 0 ? 1 : 0))
        }
        // QBB2-14: each title's tier is worked out once (it was worked out again inside every comparison of the
        // sort, about 2·n·log n times). The order is the same: tier first, then the source order.
        let tiers = items.map(tier)
        return items.indices
            .sorted { a, b in tiers[a] != tiers[b] ? tiers[a] > tiers[b] : a < b }
            .map { items[$0] }
    }

    /// Forgiving local matches (typos, other script), best first, then the most voted.
    public static func fuzzy(_ query: String, in items: [MediaItem], limit: Int = 8) -> [MediaItem] {
        items.compactMap { i -> (MediaItem, Double)? in
            let s = score(query, item: i)
            return s >= 0.5 ? (i, s) : nil
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.voteCount > $1.0.voteCount }
        .prefix(limit)
        .map(\.0)
    }
}
