import Foundation

// QBB2-23: natural-language search. A sentence such as «أفلام فضاء تشبه Interstellar مدتها أقل من ساعتين» or
// "short mystery series" is read into filters (type, genres, topics, similar-to title, runtime, cast, original
// language, minimum rating, years). Deterministic and offline: an Arabic + English word list, Arabic letters folded
// (أ إ آ → ا، ة → ه، ى → ي، no harakat, Eastern digits), the Arabic prefixes و ف ب ل ال dropped when matching. The
// on-device model (FoundationModels, iOS 26) only fills what this parser left empty (`SearchHints`).

/// A TMDB genre as the user says it, with its movie and TV ids (TV has fewer genres: nil when it has none).
public enum GenreTag: String, CaseIterable, Codable, Hashable, Sendable {
    case action, adventure, animation, comedy, crime, documentary, drama, family, fantasy, history, horror, music,
         mystery, romance, scifi, thriller, war, western, kids

    public var movieID: Int? {
        switch self {
        case .action: return 28
        case .adventure: return 12
        case .animation: return 16
        case .comedy: return 35
        case .crime: return 80
        case .documentary: return 99
        case .drama: return 18
        case .family: return 10751
        case .fantasy: return 14
        case .history: return 36
        case .horror: return 27
        case .music: return 10402
        case .mystery: return 9648
        case .romance: return 10749
        case .scifi: return 878
        case .thriller: return 53
        case .war: return 10752
        case .western: return 37
        case .kids: return 10751
        }
    }

    public var tvID: Int? {
        switch self {
        case .action, .adventure: return 10759
        case .animation: return 16
        case .comedy: return 35
        case .crime: return 80
        case .documentary: return 99
        case .drama: return 18
        case .family: return 10751
        case .fantasy, .scifi: return 10765
        case .mystery: return 9648
        case .war: return 10768
        case .western: return 37
        case .kids: return 10762
        case .history, .horror, .music, .romance, .thriller: return nil
        }
    }

    public func id(for kind: MediaKind) -> Int? { kind == .movie ? movieID : tvID }

    /// Every TMDB genre id (movie or TV) that means this tag.
    public var allIDs: Set<Int> { Set([movieID, tvID].compactMap { $0 }) }
}

/// The moods of the search page's pills.
public enum SearchMood: String, CaseIterable, Codable, Hashable, Sendable {
    case adrenaline, mindBending, space, family

    /// Genre id → weight (movie and TV ids; a negative weight pushes a title down).
    public var weights: [Int: Double] {
        switch self {
        case .adrenaline:
            return [28: 1, 10759: 1, 53: 0.9, 12: 0.6, 80: 0.5, 10752: 0.4, 878: 0.3, 10765: 0.3, 10751: -0.4, 10402: -0.5, 99: -0.6]
        case .mindBending:
            return [9648: 1, 53: 0.8, 878: 0.8, 10765: 0.7, 80: 0.5, 18: 0.3, 14: 0.2, 10751: -0.5, 35: -0.3, 10762: -0.8]
        case .space:
            return [878: 1, 10765: 1, 12: 0.5, 10759: 0.4, 14: 0.3, 9648: 0.2, 27: -0.3, 10749: -0.3]
        case .family:
            return [10751: 1, 16: 0.9, 10762: 0.9, 35: 0.7, 12: 0.5, 14: 0.4, 10402: 0.3, 27: -1, 53: -0.6, 80: -0.6, 10752: -0.5]
        }
    }

    /// An English TMDB keyword that defines the mood (looked up on TMDB at run time), if any.
    public var topic: String? { self == .space ? "space" : nil }

    /// The genres a mood's own list is built from on TMDB (OR'd), per type.
    public func seedGenres(_ kind: MediaKind) -> [Int] {
        switch (self, kind) {
        case (.adrenaline, .movie): return [28, 53]
        case (.adrenaline, .tv): return [10759]
        case (.mindBending, .movie): return [9648, 878]
        case (.mindBending, .tv): return [9648]
        case (.space, .movie): return [878]
        case (.space, .tv): return [10765]
        case (.family, .movie): return [10751]
        case (.family, .tv): return [10751, 10762]
        }
    }
}

/// What a query asked for. Every field is optional; an empty value means "not said".
public struct SearchIntent: Equatable, Hashable, Sendable {
    public var kind: MediaKind?
    public var genres: [GenreTag] = []
    /// English TMDB keywords ("space", "time travel").
    public var topics: [String] = []
    public var similarTo: String?
    public var runtimeMin: Int?
    public var runtimeMax: Int?
    public var cast: String?
    /// ISO 639-1 ("ar", "ko").
    public var language: String?
    public var minRating: Double?
    public var yearFrom: Int?
    public var yearTo: Int?
    /// TV: a miniseries (few episodes) was asked for («قصير»). Films use `runtimeMax` instead.
    public var miniseries = false
    public var mood: SearchMood?
    /// "best" / «أفضل»: sort by rating.
    public var best = false
    /// Words that were not understood (a title, a name), in the user's spelling.
    public var rest: String = ""

    public init() {}

    /// Things understood besides the type and leftover text.
    public var signalCount: Int {
        var n = genres.count + topics.count
        if similarTo != nil { n += 1 }
        if runtimeMin != nil || runtimeMax != nil { n += 1 }
        if cast != nil { n += 1 }
        if language != nil { n += 1 }
        if minRating != nil || best { n += 1 }
        if yearFrom != nil || yearTo != nil { n += 1 }
        if miniseries { n += 1 }
        if mood != nil { n += 1 }
        return n
    }

    /// Worth a "smart results" list next to the title search: a similar-to, runtime or cast always; otherwise at
    /// least one understood thing and no leftover words, or two understood things. A year alone (a title such as
    /// "1917" or "2012") or one word inside a title ("Space Jam") is not enough.
    public var isStructured: Bool {
        if similarTo != nil || runtimeMin != nil || runtimeMax != nil || cast != nil { return true }
        let yearOnly = (yearFrom != nil || yearTo != nil) && signalCount == 1
        let n = signalCount + (kind != nil ? 1 : 0)
        if rest.isEmpty { return n >= 1 && !(yearOnly && kind == nil) }
        return signalCount >= 2 || (kind != nil && signalCount >= 1 && !yearOnly)
    }
}

/// Filters chosen by hand in the filter sheet (they win over what the sentence said).
public struct SearchRefine: Equatable, Hashable, Sendable, Codable {
    public var yearFrom: Int?
    public var yearTo: Int?
    public var minRating: Double?

    public init(yearFrom: Int? = nil, yearTo: Int? = nil, minRating: Double? = nil) {
        self.yearFrom = yearFrom; self.yearTo = yearTo; self.minRating = minRating
    }

    public var isEmpty: Bool { yearFrom == nil && yearTo == nil && minRating == nil }
    public var count: Int { (yearFrom != nil || yearTo != nil ? 1 : 0) + (minRating != nil ? 1 : 0) }

    /// Local check for lists TMDB did not filter (the plain title search). A title with no year or no votes is kept
    /// only when that filter is off.
    public func accepts(_ item: MediaItem) -> Bool {
        if yearFrom != nil || yearTo != nil {
            guard let y = item.year.flatMap(Int.init) else { return false }
            if let a = yearFrom, y < a { return false }
            if let b = yearTo, y > b { return false }
        }
        if let r = minRating, item.rating < r || item.voteCount < 20 { return false }
        return true
    }

    public func applied(to intent: SearchIntent) -> SearchIntent {
        var i = intent
        if let a = yearFrom { i.yearFrom = a }
        if let b = yearTo { i.yearTo = b }
        if let r = minRating { i.minRating = r }
        return i
    }
}

/// What the on-device model read (only used to fill gaps; plain values, English genre names).
public struct SearchHints: Equatable, Sendable {
    public var kind: String = ""
    public var genres: [String] = []
    public var topics: [String] = []
    public var similarTo: String = ""
    public var maxMinutes: Int = 0
    public var minMinutes: Int = 0
    public var actor: String = ""
    public var language: String = ""
    public var minRating: Double = 0
    public var fromYear: Int = 0
    public var toYear: Int = 0
    public init() {}
}

public enum NLSearch {
    // MARK: tokens

    /// One word of the query: as typed (case kept, for titles and names) and folded (for matching).
    public struct Token: Equatable, Sendable {
        public let raw: String
        public let folded: String
        /// The folded word with Arabic prefixes dropped (و ف ب ل ك ال and their combinations), the word itself first.
        public let stems: [String]
        public var number: Double? { Double(folded) }
    }

    /// Words of the query. Punctuation splits words, except "." / "٫" between digits (7.5).
    public static func tokens(_ q: String) -> [Token] {
        var pieces: [String] = []
        var cur = ""
        let chars = Array(q)
        for (i, ch) in chars.enumerated() {
            let isDigit = ch.isNumber
            let decimalPoint = (ch == "." || ch == "٫" || ch == ",") && i > 0 && i + 1 < chars.count
                && chars[i - 1].isNumber && chars[i + 1].isNumber
            if ch.isLetter || isDigit || ch.unicodeScalars.allSatisfy({ (0x064B...0x065F).contains($0.value) || $0.value == 0x0670 }) {
                cur.append(ch)
            } else if decimalPoint {
                cur.append(".")
            } else {
                if !cur.isEmpty { pieces.append(cur); cur = "" }
            }
        }
        if !cur.isEmpty { pieces.append(cur) }
        return pieces.compactMap { p in
            // "7.5": each side folded (Eastern digits → 0-9), the point kept.
            let f = p.split(separator: ".", omittingEmptySubsequences: false)
                .map { SmartSearch.fold(String($0)).replacingOccurrences(of: " ", with: "") }
                .joined(separator: ".")
            guard !f.isEmpty, f != "." else { return nil }
            return Token(raw: p, folded: f, stems: stems(f))
        }
    }

    static func stems(_ w: String) -> [String] {
        var out = [w]
        func add(_ s: String) { if s.count >= 2 && !out.contains(s) { out.append(s) } }
        guard SmartSearch.hasArabic(w) else {
            // English plurals: "movies" → "movie", "thrillers" → "thriller".
            if w.count > 3, w.hasSuffix("s") { add(String(w.dropLast())) }
            if w.count > 4, w.hasSuffix("ies") { add(String(w.dropLast(3)) + "y") }
            return out
        }
        for p in ["وبال", "وال", "فال", "بال", "كال", "لل", "ال", "و", "ف", "ب", "ل", "ك"] where w.hasPrefix(p) && w.count - p.count >= 2 {
            add(String(w.dropFirst(p.count)))
        }
        // Feminine / plural endings: «رومانسيه» → «رومانسي», «فضائيات» → «فضائي».
        for s in out {
            if s.hasSuffix("يه") && s.count > 4 { add(String(s.dropLast())) }
            if s.hasSuffix("ات") && s.count > 4 { add(String(s.dropLast(2))) }
        }
        return out
    }

    // MARK: lexicon

    enum Concept: Equatable {
        case kind(MediaKind)
        case genre(GenreTag)
        case topic(String)
        case language(String)
        case mood(SearchMood)
        case genreAndTopic(GenreTag, String)
        case short, long, best, recent, classic
        case similar, starring, duration, rating
        case less, more, after, before, between, to
        case hour(Double), minute, hours
        case filler
    }

    /// (folded words, concept). Longer phrases are tried first.
    static let lexicon: [([String], Concept)] = {
        var l: [([String], Concept)] = []
        func add(_ words: [String], _ c: Concept) {
            for w in words { l.append((w.split(separator: " ").map { SmartSearch.fold(String($0)) }, c)) }
        }
        add(["فيلم", "افلام", "فلم", "فلام", "سينما", "movie", "movies", "film", "films", "cinema"], .kind(.movie))
        add(["مسلسل", "مسلسلات", "سيريز", "سلسله", "series", "show", "shows", "tv", "serie", "سيزون"], .kind(.tv))
        add(["اكشن", "حركه", "اكشون", "action"], .genre(.action))
        add(["مغامره", "مغامرات", "adventure", "adventures"], .genre(.adventure))
        add(["انمي", "انيمي", "anime"], .genreAndTopic(.animation, "anime"))
        add(["كرتون", "انيميشن", "رسوم متحركه", "animation", "animated", "cartoon", "cartoons"], .genre(.animation))
        add(["كوميدي", "كوميديا", "مضحك", "مضحكه", "ضحك", "comedy", "comedies", "funny"], .genre(.comedy))
        add(["جريمه", "جرايم", "جرائم", "اجرام", "crime"], .genre(.crime))
        add(["وثائقي", "وثائقيات", "documentary", "documentaries", "docs"], .genre(.documentary))
        add(["دراما", "درامي", "drama", "dramas"], .genre(.drama))
        add(["عائلي", "عايلي", "للعائله", "family"], .genre(.family))
        add(["فانتازيا", "فنتازيا", "خيالي", "سحر", "fantasy"], .genre(.fantasy))
        add(["تاريخي", "تاريخ", "history", "historical"], .genre(.history))
        add(["رعب", "مرعب", "مرعبه", "horror", "scary"], .genre(.horror))
        add(["موسيقي", "موسيقى", "music", "musical"], .genre(.music))
        add(["غموض", "غامض", "غامضه", "لغز", "الغاز", "mystery", "mysteries", "mysterious"], .genre(.mystery))
        add(["رومانسي", "رومانسيه", "رومنسي", "حب", "romance", "romantic"], .genre(.romance))
        add(["خيال علمي", "sci fi", "scifi", "science fiction", "خيال", "sf"], .genre(.scifi))
        add(["اثاره", "تشويق", "اثارة", "thriller", "thrillers", "suspense"], .genre(.thriller))
        add(["حرب", "حربي", "حروب", "war"], .genre(.war))
        add(["ويسترن", "كاوبوي", "western", "cowboy"], .genre(.western))
        add(["اطفال", "للاطفال", "kids", "children"], .genre(.kids))
        add(["فضاء", "الفضاء", "فضائي", "space", "astronaut", "رواد فضاء", "رائد فضاء"], .topic("space"))
        add(["كائنات فضائيه", "فضائيين", "alien", "aliens"], .topic("alien"))
        add(["زومبي", "zombie", "zombies"], .topic("zombie"))
        add(["سفر عبر الزمن", "السفر عبر الزمن", "time travel"], .topic("time travel"))
        add(["ذكاء اصطناعي", "روبوت", "روبوتات", "artificial intelligence", "ai", "robot", "robots"], .topic("artificial intelligence"))
        add(["سرقه", "سطو", "heist"], .topic("heist"))
        add(["قاتل متسلسل", "serial killer"], .topic("serial killer"))
        add(["ابطال خارقين", "ابطال خارقون", "خارق", "superhero", "superheroes"], .topic("superhero"))
        add(["جاسوس", "جاسوسي", "تجسس", "spy", "espionage"], .topic("spy"))
        add(["محقق", "تحقيق", "detective"], .topic("detective"))
        add(["قصه حقيقيه", "قصة حقيقية", "true story", "based on true story"], .topic("based on true story"))
        add(["نهايه العالم", "apocalypse", "post apocalyptic"], .topic("post-apocalyptic future"))
        add(["عربي", "عربيه", "مصري", "مصريه", "خليجي", "خليجيه", "سعودي", "سعوديه", "كويتي", "سوري", "arabic", "arab", "egyptian"], .language("ar"))
        add(["كوري", "كوريه", "korean", "kdrama", "k drama"], .language("ko"))
        add(["ياباني", "يابانيه", "japanese"], .language("ja"))
        add(["تركي", "تركيه", "turkish"], .language("tr"))
        add(["هندي", "هنديه", "بوليوود", "indian", "hindi", "bollywood"], .language("hi"))
        add(["اسباني", "اسبانيه", "spanish"], .language("es"))
        add(["فرنسي", "فرنسيه", "french"], .language("fr"))
        add(["صيني", "صينيه", "chinese"], .language("zh"))
        add(["انجليزي", "انقليزي", "امريكي", "اجنبي", "english", "american", "hollywood", "هوليوود"], .language("en"))
        add(["حماس", "ادرينالين", "حماسي", "adrenaline", "exciting", "thrilling"], .mood(.adrenaline))
        add(["تفكير", "يفكر", "يحير", "mind bending", "mindbending", "mind blowing", "brain"], .mood(.mindBending))
        add(["رحله فضائيه", "space trip", "space journey"], .mood(.space))
        add(["سهره عائليه", "family night"], .mood(.family))
        add(["قصير", "قصيره", "قصار", "short", "mini", "miniseries", "limited"], .short)
        add(["طويل", "طويله", "long"], .long)
        add(["افضل", "احسن", "اقوى", "best", "top", "greatest", "عالي التقييم", "عاليه التقييم", "top rated", "highly rated"], .best)
        add(["جديد", "جديده", "حديث", "حديثه", "احدث", "new", "recent", "latest"], .recent)
        add(["قديم", "قديمه", "كلاسيكي", "كلاسيك", "classic", "old"], .classic)
        add(["يشبه", "تشبه", "يشابه", "تشابه", "مشابه", "مشابهه", "شبه", "زي", "مثل", "كأنه", "like", "similar", "similar to"], .similar)
        add(["بطوله", "بطولة", "يمثل", "تمثل", "ممثل", "starring", "featuring", "stars"], .starring)
        add(["مدته", "مدتها", "مده", "طوله", "طولها", "وقته", "وقتها", "duration", "runtime", "length"], .duration)
        add(["تقييم", "تقييمه", "تقييمها", "rating", "rated", "imdb", "score", "نجوم", "tmdb"], .rating)
        add(["اقل", "اقصر", "تحت", "ما يتعدي", "ما يزيد", "حد اقصي", "less", "under", "below", "shorter", "max", "maximum", "at most", "within"], .less)
        add(["اكثر", "اطول", "فوق", "اعلي", "more", "over", "above", "longer", "at least", "minimum", "higher", "plus"], .more)
        add(["بعد", "من بعد", "after", "since", "from"], .after)
        add(["قبل", "before", "until"], .before)
        add(["بين", "between"], .between)
        add(["الي", "لين", "حتي", "to", "till"], .to)
        add(["ساعه", "hour", "hr", "h"], .hour(1))
        add(["ساعتين", "ساعتان", "2h"], .hour(2))
        add(["ساعات", "hours", "hrs"], .hours)
        add(["دقيقه", "دقايق", "دقائق", "دقيقة", "min", "mins", "minute", "minutes", "m"], .minute)
        add(["ابي", "ابغي", "ابغا", "ودي", "اريد", "عطني", "اعطني", "ابحث", "دور", "دورلي", "لي", "عن", "في", "فيه", "على", "علي",
             "او", "و", "مع", "شي", "شيء", "حلو", "حلوه", "زين", "زينه", "ممتع", "ممتعه", "اللي", "فما", "فاكثر", "واكثر", "وفوق", "يكون", "تكون", "عمل", "اعمال",
             "من", "كم", "واحد", "وحده", "ابيه", "نوع", "اقترح", "اقترحلي", "رشح", "رشحلي", "ابيها", "the", "a", "an", "of", "with",
             "and", "or", "for", "me", "i", "want", "find", "some", "good", "about", "in", "that", "which", "is", "are",
             "something", "recommend", "suggest", "give", "please", "watch", "to watch", "than"], .filler)
        // Longest phrase first; equal lengths keep the order above (a stable sort).
        return l.enumerated().sorted { $0.element.0.count != $1.element.0.count ? $0.element.0.count > $1.element.0.count : $0.offset < $1.offset }
            .map(\.element)
    }()

    /// The longest lexicon entry matching at `i`: (concept, words used).
    static func match(_ toks: [Token], at i: Int) -> (Concept, Int)? {
        for (words, c) in lexicon where i + words.count <= toks.count {
            var ok = true
            for (k, w) in words.enumerated() {
                let t = toks[i + k]
                // The first word may carry a prefix («بالفضاء»); inner words must match as written or stemmed.
                if !(t.stems.contains(w)) { ok = false; break }
            }
            if ok { return (c, words.count) }
        }
        return nil
    }

    // MARK: parse

    /// Reads a query. `year` is the current year (for «جديد»).
    public static func parse(_ query: String, year: Int) -> SearchIntent {
        let toks = tokens(query)
        var intent = SearchIntent()
        var concepts: [(Concept, Int, Int)] = []   // concept, start, length
        var i = 0
        while i < toks.count {
            if let (c, n) = match(toks, at: i) {
                concepts.append((c, i, n))
                i += n
            } else {
                i += 1
            }
        }
        var used = Set<Int>()
        func mark(_ start: Int, _ n: Int) { for k in start..<(start + n) { used.insert(k) } }
        func conceptAt(_ idx: Int) -> (Concept, Int, Int)? { concepts.first { $0.1 == idx } }

        // Stop words for a title or a name (similar-to, starring): another marker, a number, a type word.
        func isStop(_ idx: Int) -> Bool {
            if toks[idx].number != nil { return true }
            guard let (c, _, _) = conceptAt(idx) else { return false }
            switch c {
            case .filler, .topic, .genre, .language, .genreAndTopic, .mood: return false
            default: return true
            }
        }
        func phrase(after idx: Int, maxWords: Int) -> (String, Int)? {
            var j = idx
            // Skip a leading "to" / filler / type word («مثل فيلم Inception»): the type is kept.
            while j < toks.count, let (c, _, _) = conceptAt(j) {
                if c == .filler || c == .to { j += 1; continue }
                if case .kind(let k) = c { if intent.kind == nil { intent.kind = k }; j += 1; continue }
                break
            }
            var words: [Int] = []
            while j < toks.count, words.count < maxWords, !isStop(j) {
                words.append(j); j += 1
            }
            // Trailing joiners ("and", «و») are not part of the name.
            while let last = words.last, let (c, _, _) = conceptAt(last), c == .filler { words.removeLast() }
            guard let lastWord = words.last else { return nil }
            return (words.map { toks[$0].raw }.joined(separator: " "), lastWord + 1 - idx)
        }

        // Similar-to and starring first: the words after them are a title or a name, never genres.
        for (c, s, n) in concepts {
            if c == .similar, intent.similarTo == nil, let (title, len) = phrase(after: s + n, maxWords: 6) {
                intent.similarTo = title
                mark(s, n + len)
            } else if c == .starring, intent.cast == nil, let (name, len) = phrase(after: s + n, maxWords: 4) {
                intent.cast = name
                mark(s, n + len)
            }
        }

        // Numbers: runtime ("أقل من ساعتين", "under 90 min", "ساعة ونص"), years, ratings.
        let current = year
        func comparator(before idx: Int) -> Concept? {
            var k = idx - 1
            while k >= 0 && idx - k <= 3 {
                if let (c, _, _) = conceptAt(k), [.less, .more, .after, .before].contains(c) { return c }
                if conceptAt(k) == nil && toks[k].number == nil { break }
                k -= 1
            }
            // A concept spanning several words ends just before idx.
            for (c, s, n) in concepts where s + n == idx || s + n == idx - 1 {
                if [.less, .more, .after, .before].contains(c) { return c }
            }
            return nil
        }
        func markComparator(before idx: Int) {
            for (c, s, n) in concepts where s < idx && idx - (s + n) <= 2 && [.less, .more, .after, .before, .between, .duration, .rating].contains(c) {
                mark(s, n)
            }
        }
        let hasRatingWord = concepts.contains { $0.0 == .rating }
        var k = 0
        while k < toks.count {
            defer { k += 1 }
            if used.contains(k) { continue }
            // "ساعتين" / "ساعة" with no number before it.
            if let (c, s, n) = conceptAt(k), case .hour(let h) = c, s == k {
                if k > 0, toks[k - 1].number != nil { continue }
                var minutes = h * 60
                var len = n
                // «ونص» / «ونصف» / "and a half"
                if k + n < toks.count, ["ونص", "ونصف", "نص", "نصف", "half"].contains(toks[k + n].folded) { minutes += 30; len += 1 }
                // «نص ساعة»
                if k > 0, ["نص", "نصف", "half"].contains(toks[k - 1].folded), h == 1 { minutes = 30; used.insert(k - 1) }
                setRuntime(&intent, Int(minutes), comparator(before: k))
                markComparator(before: k); mark(k, len)
                continue
            }
            guard let value = toks[k].number else {
                // "2h" / "90min" in one word.
                let f = toks[k].folded
                if let r = f.range(of: "^[0-9]+(\\.[0-9]+)?(h|hr|hrs|min|mins|m)$", options: .regularExpression), r.lowerBound == f.startIndex {
                    let digits = f.prefix { $0.isNumber || $0 == "." }
                    if let v = Double(digits) {
                        let unit = f.dropFirst(digits.count)
                        let minutes = unit.hasPrefix("h") ? v * 60 : v
                        setRuntime(&intent, Int(minutes), comparator(before: k))
                        markComparator(before: k); used.insert(k)
                    }
                }
                continue
            }
            let next = k + 1 < toks.count ? conceptAt(k + 1) : nil
            if let (c, _, n) = next {
                switch c {
                case .hour, .hours:
                    var minutes = value * 60
                    var len = 1 + n
                    if k + 1 + n < toks.count, ["ونص", "ونصف", "half"].contains(toks[k + 1 + n].folded) { minutes += 30; len += 1 }
                    setRuntime(&intent, Int(minutes), comparator(before: k))
                    markComparator(before: k); mark(k, len)
                    continue
                case .minute:
                    setRuntime(&intent, Int(value), comparator(before: k))
                    markComparator(before: k); mark(k, 1 + n)
                    continue
                default: break
                }
            }
            let isYear = value >= 1900 && value <= Double(current + 1) && value == value.rounded()
            if isYear {
                let y = Int(value)
                // A range: "2010 2020", «من 2010 الى 2020», "between 2000 and 2010".
                var j = k + 1
                while j < toks.count, let (c, _, _) = conceptAt(j), c == .to || c == .filler { j += 1 }
                if j < toks.count, let v2 = toks[j].number, v2 >= 1900, v2 <= Double(current + 1), j - k <= 3 {
                    intent.yearFrom = min(y, Int(v2)); intent.yearTo = max(y, Int(v2))
                    markComparator(before: k); mark(k, j - k + 1)
                    k = j
                    continue
                }
                switch comparator(before: k) {
                case .after?, .more?: intent.yearFrom = y
                case .before?, .less?: intent.yearTo = y
                default: intent.yearFrom = y; intent.yearTo = y
                }
                markComparator(before: k); used.insert(k)
                continue
            }
            // A decade: "90s" folds to "90s"; «التسعينات» is a word (below).
            if value >= 1 && value <= 10, hasRatingWord || comparator(before: k) != nil {
                if hasRatingWord || [.more].contains(comparator(before: k)) {
                    intent.minRating = value
                    markComparator(before: k); used.insert(k)
                    continue
                }
            }
            if value > 10 && value <= 400, let c = comparator(before: k), c == .less || c == .more,
               concepts.contains(where: { $0.0 == .duration }) {
                setRuntime(&intent, Int(value), c)
                markComparator(before: k); used.insert(k)
            }
        }
        // Decades as words / "90s".
        let decades: [String: Int] = ["الخمسينات": 1950, "الستينات": 1960, "السبعينات": 1970, "الثمانينات": 1980, "التسعينات": 1990,
                                      "خمسينات": 1950, "ستينات": 1960, "سبعينات": 1970, "ثمانينات": 1980, "تسعينات": 1990,
                                      "الالفينات": 2000, "الفينات": 2000,
                                      "50s": 1950, "60s": 1960, "70s": 1970, "80s": 1980, "90s": 1990, "2000s": 2000, "2010s": 2010,
                                      "1950s": 1950, "1960s": 1960, "1970s": 1970, "1980s": 1980, "1990s": 1990]
        for (idx, t) in toks.enumerated() where !used.contains(idx) {
            if let d = t.stems.compactMap({ decades[$0] }).first {
                intent.yearFrom = d; intent.yearTo = d + 9; used.insert(idx)
            }
        }

        // Words.
        for (c, s, n) in concepts where !used.contains(s) {
            switch c {
            case .kind(let kind): if intent.kind == nil { intent.kind = kind }
            case .genre(let g): if !intent.genres.contains(g) { intent.genres.append(g) }
            case .genreAndTopic(let g, let t):
                if !intent.genres.contains(g) { intent.genres.append(g) }
                if t == "anime", intent.language == nil { intent.language = "ja" }
            case .topic(let t): if !intent.topics.contains(t) { intent.topics.append(t) }
            case .language(let l): if intent.language == nil { intent.language = l }
            case .mood(let m): if intent.mood == nil { intent.mood = m }
            case .short: intent.miniseries = true
            case .long: break
            case .best: intent.best = true
            case .recent: if intent.yearFrom == nil { intent.yearFrom = current - 2 }
            case .classic: if intent.yearTo == nil { intent.yearTo = 1999 }
            case .filler, .duration, .rating, .less, .more, .after, .before, .between, .to, .similar, .starring: break
            case .hour, .hours, .minute: break
            }
            mark(s, n)
        }
        // «قصير»: a film gets a runtime bound (≤ 100 min), a series means a miniseries.
        if intent.miniseries, intent.kind == .movie {
            intent.miniseries = false
            if intent.runtimeMax == nil { intent.runtimeMax = 100 }
        }
        // «خيال علمي» covers «خيال» alone too: keep one sci-fi.
        if intent.mood == .space, intent.genres.isEmpty { intent.genres = [.scifi] }
        intent.rest = toks.enumerated().filter { !used.contains($0.offset) }.map(\.element.raw).joined(separator: " ")
        return intent
    }

    static func setRuntime(_ intent: inout SearchIntent, _ minutes: Int, _ c: Concept?) {
        guard minutes > 0 else { return }
        switch c {
        case .more?, .after?: intent.runtimeMin = minutes
        default: intent.runtimeMax = minutes
        }
    }

    // MARK: model hints

    /// The on-device model's reading, used only where the parser found nothing. Genre names go through the same
    /// word list (English or Arabic).
    public static func merge(_ base: SearchIntent, hints h: SearchHints) -> SearchIntent {
        var i = base
        if i.kind == nil {
            let k = SmartSearch.fold(h.kind)
            if ["movie", "film", "فيلم"].contains(k) { i.kind = .movie } else if ["tv", "series", "show", "مسلسل"].contains(k) { i.kind = .tv }
        }
        if i.genres.isEmpty {
            for g in h.genres {
                if let tag = genre(named: g), !i.genres.contains(tag) { i.genres.append(tag) }
            }
        }
        if i.topics.isEmpty {
            i.topics = Array(h.topics.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && $0.count < 40 }.prefix(3))
        }
        if i.similarTo == nil, !h.similarTo.trimmingCharacters(in: .whitespaces).isEmpty { i.similarTo = h.similarTo.trimmingCharacters(in: .whitespaces) }
        if i.runtimeMax == nil, h.maxMinutes > 20, h.maxMinutes < 400 { i.runtimeMax = h.maxMinutes }
        if i.runtimeMin == nil, h.minMinutes > 20, h.minMinutes < 400 { i.runtimeMin = h.minMinutes }
        if i.cast == nil, !h.actor.trimmingCharacters(in: .whitespaces).isEmpty { i.cast = h.actor.trimmingCharacters(in: .whitespaces) }
        if i.language == nil {
            let l = h.language.lowercased().trimmingCharacters(in: .whitespaces)
            if l.count == 2, l.allSatisfy({ $0.isLetter && $0.isASCII }) { i.language = l }
        }
        if i.minRating == nil, h.minRating >= 1, h.minRating <= 10 { i.minRating = h.minRating }
        if i.yearFrom == nil, h.fromYear >= 1900, h.fromYear <= 2100 { i.yearFrom = h.fromYear }
        if i.yearTo == nil, h.toYear >= 1900, h.toYear <= 2100 { i.yearTo = h.toYear }
        return i
    }

    /// A genre named in English or Arabic ("Science Fiction", «غموض»).
    public static func genre(named name: String) -> GenreTag? {
        let toks = tokens(name)
        guard !toks.isEmpty else { return nil }
        var i = 0
        while i < toks.count {
            if let (c, n) = match(toks, at: i) {
                if case .genre(let g) = c { return g }
                if case .genreAndTopic(let g, _) = c { return g }
                i += n
            } else { i += 1 }
        }
        return nil
    }
}

// MARK: - TMDB requests for an intent

/// Ids looked up on TMDB for an intent's words.
public struct ResolvedIntent: Equatable, Sendable {
    public var keywordIDs: [Int] = []
    public var castIDs: [Int] = []
    /// The title it should be like, and its own genres / keywords.
    public var reference: MediaItem?
    public var referenceKeywordIDs: [Int] = []
    public init() {}
}

public enum DiscoverPlan {
    /// The types to ask: the one said, the reference title's, or both.
    public static func kinds(_ intent: SearchIntent, reference: MediaItem?) -> [MediaKind] {
        if let k = intent.kind { return [k] }
        if let r = reference { return [r.kind] }
        // Cast can only be filtered for films on TMDB discover.
        if intent.cast != nil { return [.movie] }
        if intent.miniseries { return [.tv] }
        return [.movie, .tv]
    }

    /// discover/movie or discover/tv for the intent.
    public static func endpoint(_ intent: SearchIntent, kind: MediaKind, resolved r: ResolvedIntent, mood: SearchMood? = nil) -> Endpoint {
        var q: [String: String] = ["include_adult": "false", "page": "1"]
        var genres = intent.genres.compactMap { $0.id(for: kind) }
        var dedup: [Int] = []
        for g in genres where !dedup.contains(g) { dedup.append(g) }
        genres = dedup
        if genres.isEmpty, let ref = r.reference {
            // Like a title: its first two genres, either one (ranked by overlap afterwards). A series asked for
            // like a film gets the same genres in TV's list.
            var own: [Int] = []
            if ref.kind == kind {
                own = ref.genreIDs
            } else {
                for tag in GenreTag.allCases {
                    if let from = tag.id(for: ref.kind), ref.genreIDs.contains(from), let to = tag.id(for: kind), !own.contains(to) { own.append(to) }
                }
            }
            if !own.isEmpty { q["with_genres"] = own.prefix(2).map(String.init).joined(separator: "|") }
        } else if !genres.isEmpty {
            q["with_genres"] = genres.map(String.init).joined(separator: ",")
        } else if let mood, intent.topics.isEmpty {
            q["with_genres"] = mood.seedGenres(kind).map(String.init).joined(separator: "|")
        }
        let keywords = r.keywordIDs + r.referenceKeywordIDs.prefix(5)
        if !keywords.isEmpty {
            var seen = Set<Int>()
            q["with_keywords"] = keywords.filter { seen.insert($0).inserted }.map(String.init).joined(separator: "|")
        }
        if let a = intent.runtimeMin { q["with_runtime.gte"] = String(a) }
        if let b = intent.runtimeMax { q["with_runtime.lte"] = String(b) }
        if kind == .movie, !r.castIDs.isEmpty { q["with_cast"] = r.castIDs.map(String.init).joined(separator: "|") }
        if let l = intent.language { q["with_original_language"] = l }
        let dateKey = kind == .movie ? "primary_release_date" : "first_air_date"
        if let y = intent.yearFrom { q["\(dateKey).gte"] = "\(y)-01-01" }
        if let y = intent.yearTo { q["\(dateKey).lte"] = "\(y)-12-31" }
        if kind == .tv, intent.miniseries { q["with_type"] = "2" }
        if let m = intent.minRating {
            q["vote_average.gte"] = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), m)
        }
        if intent.best {
            q["sort_by"] = "vote_average.desc"
            q["vote_count.gte"] = kind == .movie ? "500" : "200"
        } else {
            q["sort_by"] = "popularity.desc"
            // A floor of votes so a rating filter is not met by a title with three votes.
            q["vote_count.gte"] = intent.minRating != nil ? "100" : "20"
        }
        return Endpoint("discover/\(kind.rawValue)", q)
    }

    /// The keyword id TMDB has for a word (search/keyword), exact name first.
    public static func keywordID(from data: Data, matching word: String) -> Int? {
        struct Page: Decodable { struct K: Decodable { let id: Int; let name: String? }; let results: [K]? }
        guard let list = (try? JSONDecoder().decode(Page.self, from: data))?.results, !list.isEmpty else { return nil }
        let w = word.lowercased()
        return (list.first { ($0.name ?? "").lowercased() == w } ?? list.first)?.id
    }

    /// A title's keyword ids (movie/{id}/keywords has "keywords", tv/{id}/keywords has "results").
    public static func keywordIDs(from data: Data) -> [Int] {
        struct K: Decodable { let id: Int }
        struct Body: Decodable { let keywords: [K]?; let results: [K]? }
        guard let b = try? JSONDecoder().decode(Body.self, from: data) else { return [] }
        return (b.keywords ?? b.results ?? []).map(\.id)
    }

    /// The best title for a typed name: the closest spelling (typos forgiven), then the most voted.
    public static func bestTitle(_ name: String, in items: [MediaItem], kind: MediaKind? = nil) -> MediaItem? {
        let scored = items.filter { kind == nil || $0.kind == kind }.map { ($0, SmartSearch.score(name, item: $0)) }.filter { $0.1 >= 0.5 }
        return scored.max { a, b in
            if abs(a.1 - b.1) > 0.05 { return a.1 < b.1 }
            return a.0.voteCount < b.0.voteCount
        }?.0
    }

    /// Lists merged by turns (movies, series, movies…), each title once.
    public static func interleave(_ lists: [[MediaItem]]) -> [MediaItem] {
        var out: [MediaItem] = []
        var seen = Set<String>()
        let longest = lists.map(\.count).max() ?? 0
        for i in 0..<longest {
            for l in lists where i < l.count && seen.insert(l[i].id).inserted { out.append(l[i]) }
        }
        return out
    }

    /// Local check of what an item's list data can tell (recommendations are not filtered by TMDB).
    public static func accepts(_ item: MediaItem, _ intent: SearchIntent) -> Bool {
        if let k = intent.kind, item.kind != k { return false }
        if let l = intent.language, item.originalLanguage != l { return false }
        if let m = intent.minRating, item.rating < m { return false }
        if intent.yearFrom != nil || intent.yearTo != nil {
            guard let y = item.year.flatMap(Int.init) else { return false }
            if let a = intent.yearFrom, y < a { return false }
            if let b = intent.yearTo, y > b { return false }
        }
        let wanted = intent.genres.compactMap { $0.id(for: item.kind) }
        if !wanted.isEmpty, !wanted.allSatisfy({ item.genreIDs.contains($0) }) { return false }
        return true
    }
}

// MARK: - Ranking and moods

public enum DiscoverRanker {
    /// How well a title fits a mood (−1…1 roughly) and the genres that made it fit, strongest first.
    public static func moodFit(_ item: MediaItem, _ mood: SearchMood) -> (score: Double, genres: [Int]) {
        let w = mood.weights
        var s = 0.0
        var hits: [(Int, Double)] = []
        for g in item.genreIDs {
            guard let v = w[g] else { continue }
            s += v
            if v > 0 { hits.append((g, v)) }
        }
        let norm = item.genreIDs.isEmpty ? 0 : s / max(1.5, Double(min(item.genreIDs.count, 4)) * 0.75)
        return (min(1.2, norm), hits.sorted { $0.1 > $1.1 }.map(\.0))
    }

    /// Quality from the list's own figures: rating weighted by how many voted.
    public static func quality(_ item: MediaItem) -> Double {
        let votes = min(1, log10(Double(max(0, item.voteCount)) + 1) / 3.3)
        return (item.rating / 10) * votes
    }

    /// Ranks a list for an intent and mood. `similar` are the reference title's recommendations (their order counts).
    /// The reference title itself is removed. Stable for equal scores.
    public static func rank(_ items: [MediaItem], intent: SearchIntent, mood: SearchMood?, similar: [MediaItem] = [],
                            exclude: String? = nil) -> [MediaItem] {
        var recRank: [String: Int] = [:]
        for (i, s) in similar.enumerated() where recRank[s.id] == nil { recRank[s.id] = i }
        let wantGenres = Set(intent.genres.flatMap { Array($0.allIDs) })
        let scored: [(Int, MediaItem, Double)] = items.enumerated().compactMap { idx, item in
            if item.id == exclude { return nil }
            var s = quality(item) * 1.2
            // Source order (TMDB relevance / popularity) still counts a little.
            s += max(0, 0.4 - Double(idx) * 0.01)
            if !wantGenres.isEmpty { s += Double(item.genreIDs.filter { wantGenres.contains($0) }.count) * 0.15 }
            if let r = recRank[item.id] { s += 0.9 * max(0.2, 1 - Double(r) / 30) }
            if let mood { s += moodFit(item, mood).score * 0.8 }
            if item.posterPath == nil { s -= 0.5 }
            return (idx, item, s)
        }
        return scored.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map(\.1)
    }

    /// Re-ranks a plain title search for a mood: close title matches stay first, the rest by mood.
    public static func rerankTitles(_ items: [MediaItem], query: String, mood: SearchMood) -> [MediaItem] {
        let scored = items.enumerated().map { idx, item -> (Int, MediaItem, Double) in
            // Title match tiers (exact 1, starts with 0.9, …) weigh far more than the mood.
            let t = SmartSearch.score(query, item: item)
            let s = (t >= 0.74 ? t * 30 : 0) + moodFit(item, mood).score + quality(item) * 0.5 - Double(idx) * 0.02
            return (idx, item, s)
        }
        return scored.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map(\.1)
    }

    /// The pool «اختر لي عشوائياً» picks from: well rated, enough votes, a poster, fitting the mood when one is on.
    /// Loosened step by step so a short list still gives a pick.
    public static func surprisePool(_ items: [MediaItem], mood: SearchMood?) -> [MediaItem] {
        let withArt = items.filter { $0.posterPath != nil }
        let steps: [(Double, Int)] = [(7.0, 300), (6.5, 100), (6.0, 20), (0, 0)]
        for (r, v) in steps {
            var pool = withArt.filter { $0.rating >= r && $0.voteCount >= v }
            if let mood { pool = pool.filter { moodFit($0, mood).score > 0.15 } }
            if pool.count >= 3 || (r == 0 && !pool.isEmpty) { return pool }
        }
        return withArt
    }
}
