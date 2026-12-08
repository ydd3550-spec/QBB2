import Foundation

/// Clean names for audio and subtitle tracks: "Korean DDP 5.1 ~ 4kHdHub.com - [Korean]" → "Korean 5.1".
/// Language first (in English, as the files name them), then the channels, nothing from the release site.
public enum TrackName {
    /// ISO 639-1 → name.
    static let names: [String: String] = [
        "en": "English", "ar": "Arabic", "hi": "Hindi", "ta": "Tamil", "te": "Telugu", "ml": "Malayalam",
        "kn": "Kannada", "bn": "Bengali", "pa": "Punjabi", "it": "Italian", "fr": "French", "es": "Spanish",
        "ru": "Russian", "de": "German", "pt": "Portuguese", "tr": "Turkish", "ko": "Korean", "ja": "Japanese",
        "zh": "Chinese", "pl": "Polish", "uk": "Ukrainian", "th": "Thai", "vi": "Vietnamese", "id": "Indonesian",
        "nl": "Dutch", "sv": "Swedish", "da": "Danish", "no": "Norwegian", "fa": "Persian", "he": "Hebrew",
        "el": "Greek", "cs": "Czech", "hu": "Hungarian", "ro": "Romanian", "fi": "Finnish", "ms": "Malay",
        "ur": "Urdu", "mr": "Marathi", "gu": "Gujarati", "bg": "Bulgarian", "hr": "Croatian", "sr": "Serbian",
        "sk": "Slovak", "sl": "Slovenian", "lt": "Lithuanian", "lv": "Latvian", "et": "Estonian", "ca": "Catalan"
    ]

    /// Three-letter and other codes an add-on or a file may use → ISO 639-1.
    static let codes: [String: String] = [
        "eng": "en", "ara": "ar", "hin": "hi", "tam": "ta", "tel": "te", "mal": "ml", "kan": "kn", "ben": "bn",
        "pan": "pa", "ita": "it", "fre": "fr", "fra": "fr", "spa": "es", "rus": "ru", "ger": "de", "deu": "de",
        "por": "pt", "pob": "pt", "tur": "tr", "kor": "ko", "jpn": "ja", "chi": "zh", "zho": "zh", "pol": "pl",
        "ukr": "uk", "tha": "th", "vie": "vi", "ind": "id", "dut": "nl", "nld": "nl", "swe": "sv", "dan": "da",
        "nor": "no", "nob": "no", "per": "fa", "fas": "fa", "heb": "he", "gre": "el", "ell": "el", "cze": "cs",
        "ces": "cs", "hun": "hu", "rum": "ro", "ron": "ro", "fin": "fi", "may": "ms", "msa": "ms", "urd": "ur",
        "mar": "mr", "guj": "gu", "bul": "bg", "hrv": "hr", "scr": "hr", "srp": "sr", "scc": "sr", "slo": "sk",
        "slk": "sk", "slv": "sl", "lit": "lt", "lav": "lv", "est": "et", "cat": "ca",
        "pt-br": "pt", "pt_br": "pt", "zh-cn": "zh", "zh-tw": "zh", "es-419": "es", "es-mx": "es"
    ]

    /// Three-letter codes that are never ordinary words, safe to read inside a free-form track title.
    static let safeCodes: Set<String> = ["eng", "ara", "hin", "jpn", "kor", "chi", "zho", "spa", "fra", "fre", "ger", "deu",
                                         "ita", "rus", "tur", "por", "pol", "ukr", "vie", "heb", "swe", "nld", "ces", "ron", "ell"]

    /// ISO 639-1 code for "ara", "en", "English", "Arabic", "pt-BR"; nil when it is not a language.
    public static func languageCode(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return nil }
        if names[t] != nil { return t }
        if let c = codes[t] { return c }
        if let hit = names.first(where: { $0.value.lowercased() == t }) { return hit.key }
        if t.count > 3, let dash = t.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            return languageCode(String(t[..<dash]))
        }
        return LanguageTags.words[t]
    }

    /// English name for an ISO 639-1 code.
    public static func languageName(_ code: String) -> String? { names[code.lowercased()] }

    /// The language a track names first: the "[Language]" a player adds wins, then the first language word.
    public static func language(in raw: String) -> String? {
        if let open = raw.lastIndex(of: "["), let close = raw.lastIndex(of: "]"), open < close {
            let inside = String(raw[raw.index(after: open)..<close])
            if let c = languageCode(inside) { return c }
        }
        let t = LanguageTags.tokens(raw)
        for (i, w) in t.enumerated() {
            guard let c = LanguageTags.words[w] ?? (safeCodes.contains(w) ? codes[w] : nil) else { continue }
            // "Eng Subs" names a subtitle, not this track's language.
            if i + 1 < t.count, LanguageTags.plainSubWords.contains(t[i + 1]) { continue }
            return c
        }
        return nil
    }

    /// "5.1", "7.1", "2.0" (stereo), "1.0" (mono); nil when it says nothing.
    static func channels(in raw: String) -> String? {
        let lower = raw.lowercased()
        if let r = lower.range(of: #"(?<![0-9.])([1-7])\.([01])(?![0-9])"#, options: .regularExpression) {
            return String(lower[r])
        }
        if lower.range(of: #"\b(stereo|2ch)\b"#, options: .regularExpression) != nil { return "2.0" }
        if lower.range(of: #"\b(6ch)\b"#, options: .regularExpression) != nil { return "5.1" }
        if lower.range(of: #"\b(8ch)\b"#, options: .regularExpression) != nil { return "7.1" }
        if lower.range(of: #"\bmono\b"#, options: .regularExpression) != nil { return "1.0" }
        return nil
    }

    /// A clean audio track name, or nil when the name says nothing useful ("Track 1").
    public static func audio(_ raw: String) -> String? {
        let lower = raw.lowercased()
        var parts: [String] = []
        if let c = language(in: raw), let n = names[c] { parts.append(n) }
        if let ch = channels(in: raw) { parts.append(ch) }
        if lower.contains("atmos") { parts.append("Atmos") }
        if lower.contains("commentary") { parts.append("Commentary") }
        guard parts.isEmpty else { return parts.joined(separator: " ") }
        return plainTitle(raw)
    }

    /// A clean subtitle track name ("Arabic", "English SDH", "English Forced").
    public static func subtitle(_ raw: String) -> String? {
        let lower = raw.lowercased()
        var parts: [String] = []
        if let c = language(in: raw), let n = names[c] { parts.append(n) }
        if lower.range(of: #"\bsdh\b"#, options: .regularExpression) != nil { parts.append("SDH") }
        if lower.contains("forced") { parts.append("Forced") }
        guard parts.isEmpty else { return parts.joined(separator: " ") }
        return plainTitle(raw)
    }

    /// The name without the release site, the bracket the player adds and codec noise; nil for "Track 3".
    static func plainTitle(_ raw: String) -> String? {
        var s = raw
        for sep in [" ~ ", "~", " | ", " - ["] {
            if let r = s.range(of: sep) { s = String(s[..<r.lowerBound]) }
        }
        if let r = s.range(of: #"\[[^\]]*\]"#, options: .regularExpression) { s.removeSubrange(r) }
        let words = s.split(separator: " ").map(String.init).filter { w in
            let l = w.lowercased()
            if l.contains(".com") || l.contains(".org") || l.contains(".net") || l.contains("www") || l.contains("://") { return false }
            if l.range(of: #"^[0-9]+kbps$"#, options: .regularExpression) != nil { return false }
            return true
        }
        let out = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -_.:,"))
        if out.isEmpty || out.range(of: #"^(track|audio|subtitle|piste|pista)\s*[0-9]*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return nil
        }
        return out
    }

    /// Names for a whole list: clean names, the fallback for the ones that say nothing, and a number added when two
    /// end up the same ("English 5.1", "English 5.1 · 2").
    public static func labels(_ raws: [String], clean: (String) -> String?, fallback: (Int) -> String) -> [String] {
        var out: [String] = []
        var count: [String: Int] = [:]
        for (i, r) in raws.enumerated() {
            let base = clean(r) ?? fallback(i + 1)
            let n = (count[base] ?? 0) + 1
            count[base] = n
            out.append(n == 1 ? base : "\(base) · \(n)")
        }
        return out
    }
}

/// Finds a frame painted around a picture (a light margin, bars, a thin gold line) so it can be cropped off: a band
/// along an edge where every column (or row) repeats the next one. Works on a small grey copy of the picture.
public enum ArtFrame {
    public struct Insets: Equatable, Sendable {
        public var left = 0, right = 0, top = 0, bottom = 0
        public init(left: Int = 0, right: Int = 0, top: Int = 0, bottom: Int = 0) {
            self.left = left; self.right = right; self.top = top; self.bottom = bottom
        }
        public var isZero: Bool { left == 0 && right == 0 && top == 0 && bottom == 0 }
    }

    /// `luma`: width × height grey values, row by row. Returns the pixels to cut from each edge (0 when no frame).
    public static func insets(luma: [UInt8], width w: Int, height h: Int) -> Insets {
        guard w >= 16, h >= 16, luma.count >= w * h else { return Insets() }
        func px(_ x: Int, _ y: Int) -> Int { Int(luma[y * w + x]) }
        // Share of rows where column x repeats column x+1 (or of columns where row y repeats row y+1). A share, not
        // an average, so a figure stepping out over the frame (posters do that) does not hide it.
        let tol = 4
        func colFlat(_ x: Int) -> Double {
            var n = 0
            for y in 0..<h where abs(px(x, y) - px(x + 1, y)) <= tol { n += 1 }
            return Double(n) / Double(h)
        }
        func rowFlat(_ y: Int) -> Double {
            var n = 0
            for x in 0..<w where abs(px(x, y) - px(x, y + 1)) <= tol { n += 1 }
            return Double(n) / Double(w)
        }
        let flat = 0.75
        let maxCols = max(2, w * 14 / 100), maxRows = max(2, h * 14 / 100)
        func band(_ limit: Int, _ share: (Int) -> Double) -> Int {
            var k = 0
            while k < limit, share(k) >= flat { k += 1 }
            return k
        }
        var left = band(maxCols) { colFlat($0) }
        var right = band(maxCols) { colFlat(w - 2 - $0) }
        var top = band(maxRows) { rowFlat($0) }
        var bottom = band(maxRows) { rowFlat(h - 2 - $0) }
        // QBB2-20: a DARK band is never a frame. Dark key art (night skies, black cloaks: Avengers: Doomsday's text-free
        // poster) has calm dark edges that read as "flat", and cutting them on all four sides zoomed the hero into the
        // middle of the picture. Painted frames are light (a cream margin, a gold line); a black edge on a black card
        // needs no cut at all.
        func meanCols(_ x0: Int, _ n: Int) -> Int {
            guard n > 0 else { return 255 }
            var sum = 0
            for y in 0..<h { for x in x0..<(x0 + n) { sum += px(x, y) } }
            return sum / (n * h)
        }
        func meanRows(_ y0: Int, _ n: Int) -> Int {
            guard n > 0 else { return 255 }
            var sum = 0
            for y in y0..<(y0 + n) { for x in 0..<w { sum += px(x, y) } }
            return sum / (n * w)
        }
        let dark = 48
        if left > 0, meanCols(0, left) < dark { left = 0 }
        if right > 0, meanCols(w - right, right) < dark { right = 0 }
        if top > 0, meanRows(0, top) < dark { top = 0 }
        if bottom > 0, meanRows(h - bottom, bottom) < dark { bottom = 0 }
        let minCols = max(2, w * 15 / 1000), minRows = max(2, h * 15 / 1000)
        // A side frame counts only when both sides have one of a similar size (a painted frame is symmetric; a dark
        // wall at one edge of a photo is not a frame).
        if left < minCols || right < minCols || max(left, right) > 2 * min(left, right) + 2 { left = 0; right = 0 }
        if top < minRows { top = 0 }
        if bottom < minRows { bottom = 0 }
        // The frame ends in a line (gold, white): cut a little past the flat band too.
        let padX = max(1, w * 35 / 1000), padY = max(1, h * 15 / 1000)
        if left > 0 { left += padX; right += padX }
        if top > 0 { top += padY }
        if bottom > 0 { bottom += padY }
        // Never cut more than a fifth from a side.
        return Insets(left: min(left, w / 5), right: min(right, w / 5), top: min(top, h / 5), bottom: min(bottom, h / 5))
    }
}

/// QBB2-16: a flag shown next to a language in the subtitle and sound lists (display only). A language is not a
/// country, so one usual flag per language is used. (StreamRanking's table goes the other way, country → language
/// for reading release names, where "AR" is Argentina; it is not used for this.)
public enum LanguageFlag {
    static let flags: [String: String] = [
        "ar": "🇸🇦", "en": "🇺🇸", "tr": "🇹🇷", "fr": "🇫🇷", "es": "🇪🇸", "pt": "🇵🇹", "pb": "🇧🇷", "de": "🇩🇪", "it": "🇮🇹",
        "ru": "🇷🇺", "hi": "🇮🇳", "ur": "🇵🇰", "fa": "🇮🇷", "he": "🇮🇱", "ja": "🇯🇵", "ko": "🇰🇷", "zh": "🇨🇳", "el": "🇬🇷",
        "nl": "🇳🇱", "sv": "🇸🇪", "da": "🇩🇰", "no": "🇳🇴", "nb": "🇳🇴", "fi": "🇫🇮", "pl": "🇵🇱", "cs": "🇨🇿", "ro": "🇷🇴",
        "hu": "🇭🇺", "uk": "🇺🇦", "id": "🇮🇩", "ms": "🇲🇾", "th": "🇹🇭", "vi": "🇻🇳", "bn": "🇧🇩", "ta": "🇮🇳", "te": "🇮🇳",
        "ml": "🇮🇳", "kn": "🇮🇳", "hr": "🇭🇷", "sr": "🇷🇸", "sl": "🇸🇮", "bg": "🇧🇬", "sk": "🇸🇰", "ku": "🇮🇶", "az": "🇦🇿",
        "sq": "🇦🇱", "bs": "🇧🇦", "et": "🇪🇪", "lv": "🇱🇻", "lt": "🇱🇹", "ka": "🇬🇪", "hy": "🇦🇲", "tl": "🇵🇭", "sw": "🇰🇪",
        "pa": "🇮🇳", "mk": "🇲🇰", "is": "🇮🇸", "ca": "🇪🇸",
    ]

    /// The flag for a language as any list writes it ("ar", "ara", "Arabic", "pob" / "pt-BR" → 🇧🇷); 🌐 when unknown.
    public static func emoji(for raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "🌐" }
        let t = raw.lowercased()
        if ["pob", "pt-br", "pt_br", "ptbr", "brazilian", "brazilian portuguese", "brazilian_portuguese"].contains(t) { return "🇧🇷" }
        guard let code = TrackName.languageCode(t) ?? (flags[t] != nil ? t : nil) else { return "🌐" }
        return flags[code] ?? "🌐"
    }
}
