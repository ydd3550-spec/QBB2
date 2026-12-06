import Foundation

/// QBB2-11 item 6: the translate button under a story, a biography or an episode description (Apple's on-device
/// translation, into the language chosen in the app's Settings). This is the pure part: when the button is offered,
/// and how a long text is cut into pieces the translator takes well (paragraphs, then sentences) and put back
/// together with every line break exactly where it was. A piece that comes back missing or empty means the whole
/// translation is dropped and the original stays: never a half-translated text.
public enum TranslationText {
    public struct Piece: Equatable, Sendable {
        /// What is sent to the translator (never empty, never only spaces).
        public let text: String
        /// Exactly what followed it in the original (line breaks, spaces); put back after its translation.
        public let after: String
    }

    /// Offered when the text is long enough to be worth it and its language (as detected on the phone) is known and
    /// differs from the app's language. Language codes are compared by their first part ("en-US" = "en").
    public static func offer(detected: String?, appLanguage: String, text: String) -> Bool {
        guard let d = detected?.lowercased(), !d.isEmpty, d != "und" else { return false }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 12 else { return false }
        return primary(d) != primary(appLanguage.lowercased())
    }

    static func primary(_ code: String) -> String {
        String(code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(code))
    }

    /// Cuts `text` into pieces of at most `maxLength` characters: by paragraph (line breaks kept exactly), a long
    /// paragraph at sentence ends, a very long sentence at a space.
    public static func split(_ text: String, maxLength: Int = 900) -> [Piece] {
        let limit = max(40, maxLength)
        var pieces: [Piece] = []
        let chars = Array(text)
        var i = 0
        // Leading line breaks / spaces carry no meaning and are left out.
        while i < chars.count, chars[i].isWhitespace { i += 1 }
        while i < chars.count {
            var para = ""
            while i < chars.count, !chars[i].isNewline { para.append(chars[i]); i += 1 }
            var sep = ""
            while i < chars.count, chars[i].isNewline || (chars[i].isWhitespace && sepHasNewline(sep)) {
                sep.append(chars[i]); i += 1
            }
            // Spaces at the end of the paragraph belong to the separator.
            var body = para
            var trail = ""
            while let last = body.last, last.isWhitespace { trail = String(last) + trail; body.removeLast() }
            if body.isEmpty {
                if let prev = pieces.popLast() { pieces.append(Piece(text: prev.text, after: prev.after + trail + sep)) }
                continue
            }
            let cut = cutParagraph(body, limit: limit)
            for (k, part) in cut.enumerated() {
                let after = k == cut.count - 1 ? trail + sep : part.after
                pieces.append(Piece(text: part.text, after: after))
            }
        }
        return pieces
    }

    private static func sepHasNewline(_ s: String) -> Bool { s.contains(where: { $0.isNewline }) }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "؟", "。", "！", "？", "…", "۔", "।"]

    private static func cutParagraph(_ p: String, limit: Int) -> [Piece] {
        guard p.count > limit else { return [Piece(text: p, after: "")] }
        // Sentences with the spaces after them.
        var sentences: [(text: String, space: String)] = []
        var cur = ""
        let cs = Array(p)
        var j = 0
        while j < cs.count {
            cur.append(cs[j])
            let endsHere = sentenceEnds.contains(cs[j]) && (j + 1 == cs.count || cs[j + 1].isWhitespace || "。！？".contains(cs[j]))
            j += 1
            if endsHere {
                var space = ""
                while j < cs.count, cs[j].isWhitespace { space.append(cs[j]); j += 1 }
                sentences.append((cur, space))
                cur = ""
            }
        }
        if !cur.isEmpty { sentences.append((cur, "")) }
        // Group sentences into pieces under the limit; a sentence longer than the limit is cut at spaces.
        var out: [Piece] = []
        var chunk = ""
        var chunkSpace = ""
        func flush() {
            if !chunk.isEmpty { out.append(Piece(text: chunk, after: chunkSpace)) }
            chunk = ""; chunkSpace = ""
        }
        for s in sentences {
            if s.text.count > limit {
                flush()
                let words = cutWords(s.text, limit: limit)
                for (k, w) in words.enumerated() {
                    out.append(Piece(text: w.text, after: k == words.count - 1 ? s.space : w.after))
                }
                continue
            }
            let candidate = chunk.isEmpty ? s.text : chunk + chunkSpace + s.text
            if candidate.count > limit {
                flush()
                chunk = s.text
            } else {
                chunk = candidate
            }
            chunkSpace = s.space
        }
        flush()
        return out
    }

    private static func cutWords(_ s: String, limit: Int) -> [Piece] {
        var out: [Piece] = []
        var rest = Substring(s)
        while rest.count > limit {
            let window = rest.prefix(limit)
            if let space = window.lastIndex(where: { $0.isWhitespace }), space > rest.startIndex {
                let text = String(rest[rest.startIndex..<space])
                var k = space
                var gap = ""
                while k < rest.endIndex, rest[k].isWhitespace { gap.append(rest[k]); k = rest.index(after: k) }
                out.append(Piece(text: text, after: gap))
                rest = rest[k...]
            } else {
                out.append(Piece(text: String(window), after: ""))
                rest = rest.dropFirst(limit)
            }
        }
        if !rest.isEmpty { out.append(Piece(text: String(rest), after: "")) }
        return out
    }

    /// The translated pieces with the original line breaks put back. Nil (keep the original) when any piece is
    /// missing or came back empty.
    public static func join(_ pieces: [Piece], _ translated: [String]) -> String? {
        guard !pieces.isEmpty, pieces.count == translated.count else { return nil }
        var out = ""
        for (p, t) in zip(pieces, translated) {
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            out += clean + p.after
        }
        return out
    }
}
