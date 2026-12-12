import Foundation

/// Audit 6: Cinemeta's `/meta/<type>/<imdb id>.json` answer as a typed `Decodable` (was untyped
/// `JSONSerialization` in three places in the app). Cinemeta mixes types (a rating can be "8.4" or 8.4, a season
/// 1 or "1"), so every field is read leniently and a bad field never fails the whole answer.
public struct CinemetaResponse: Decodable, Sendable {
    public let meta: Meta?

    public struct Meta: Decodable, Sendable {
        /// The rating as Cinemeta wrote it (string or number), nil when absent.
        public let imdbRating: Lenient.Number?
        /// The awards sentence ("Won 4 Oscars. 120 wins & 300 nominations total"), nil when absent.
        public let awards: String?
        public let videos: [Video]

        private enum Keys: String, CodingKey { case imdbRating, awards, videos }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            imdbRating = try? c.decodeIfPresent(Lenient.Number.self, forKey: .imdbRating)
            awards = try? c.decodeIfPresent(String.self, forKey: .awards)
            videos = (try? c.decodeIfPresent(Lenient.List<Video>.self, forKey: .videos))?.items ?? []
        }
    }

    public struct Video: Decodable, Sendable {
        public let season: Lenient.Number?
        public let episode: Lenient.Number?
        public let number: Lenient.Number?
        public let thumbnail: String?

        private enum Keys: String, CodingKey { case season, episode, number, thumbnail }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            season = try? c.decodeIfPresent(Lenient.Number.self, forKey: .season)
            episode = try? c.decodeIfPresent(Lenient.Number.self, forKey: .episode)
            number = try? c.decodeIfPresent(Lenient.Number.self, forKey: .number)
            thumbnail = try? c.decodeIfPresent(String.self, forKey: .thumbnail)
        }

        /// The episode number: `episode` as a number first, then `number`, then `episode` written as text
        /// (the order the app always used).
        public var episodeNumber: Int? { episode?.numberInt ?? number?.numberInt ?? episode?.textInt }
        /// The season, as a number or as text.
        public var seasonNumber: Int? { season?.numberInt ?? season?.textInt }
    }

    /// The IMDb rating with one decimal ("8.4"), nil when absent, zero or not a number.
    public var rating: String? {
        guard let value = meta?.imdbRating?.double, value > 0 else { return nil }
        return String(format: "%.1f", value)
    }

    /// Each episode's thumbnail by "season:episode" (http/https links only).
    public var thumbs: [String: URL] {
        var out: [String: URL] = [:]
        for v in meta?.videos ?? [] {
            guard let s = v.seasonNumber, let e = v.episodeNumber, let t = v.thumbnail, let u = URL(string: t),
                  u.scheme?.hasPrefix("http") == true else { continue }
            out["\(s):\(e)"] = u
        }
        return out
    }

    /// The Cinemeta meta link for an IMDb id, nil when the id is not an IMDb id.
    public static func url(imdbID: String, movie: Bool) -> URL? {
        guard imdbID.hasPrefix("tt") else { return nil }
        return URL(string: "https://v3-cinemeta.strem.io/meta/\(movie ? "movie" : "series")/\(imdbID).json")
    }
}

/// Apple's App Store lookup answer (`itunes.apple.com/lookup?id=`), only the icon links the app uses.
public struct AppStoreLookup: Decodable, Sendable {
    public let results: [Item]

    public struct Item: Decodable, Sendable {
        public let artworkUrl100: String?
        public let artworkUrl60: String?
    }

    /// The first result's icon link (100 px, else 60 px).
    public var artwork: String? { results.first.flatMap { $0.artworkUrl100 ?? $0.artworkUrl60 } }
}

/// Lenient JSON pieces for loosely typed APIs.
public enum Lenient {
    /// A number written as a JSON number or as text. Keeps which one it was, because callers give them different
    /// priority.
    public enum Number: Decodable, Sendable, Equatable {
        case number(Double)
        case text(String)

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) {
                self = .number(d)
            } else {
                self = .text(try c.decode(String.self))
            }
        }

        /// The value whichever way it was written (nil for text that is not a number).
        public var double: Double? {
            switch self {
            case .number(let d): d
            case .text(let s): Double(s)
            }
        }

        /// The value when written as a whole JSON number.
        public var numberInt: Int? {
            if case .number(let d) = self, d.rounded() == d, abs(d) < Double(Int.max) { return Int(d) }
            return nil
        }

        /// The value when written as text holding a whole number.
        public var textInt: Int? {
            if case .text(let s) = self { return Int(s) }
            return nil
        }
    }

    /// An array that skips the elements it cannot decode instead of failing.
    public struct List<Element: Decodable>: Decodable {
        public let items: [Element]

        /// Accepts any value without reading it, so a bad element is stepped over.
        private struct Skip: Decodable {
            init(from decoder: Decoder) throws {}
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            var out: [Element] = []
            while !c.isAtEnd {
                if let v = try? c.decode(Element.self) {
                    out.append(v)
                } else {
                    _ = try? c.decode(Skip.self)
                }
            }
            items = out
        }
    }
}
