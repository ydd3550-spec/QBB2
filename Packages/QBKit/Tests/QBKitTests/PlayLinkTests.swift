import XCTest
@testable import QBKit

final class PlayLinkTests: XCTestCase {
    func testParsesWebsiteLink() throws {
        let stream = "https://pub-1.r2.dev/Movie.2024/file.mkv?X-Amz-Date=20261204T100000Z&sig=a+b/c"
        let enc = stream.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let url = URL(string: "qbb2://play?url=\(enc)&title=The%20Batman&tmdb=414906&type=movie")!
        let link = try XCTUnwrap(PlayLink.parse(url))
        XCTAssertEqual(link.title, "The Batman")
        XCTAssertEqual(link.tmdbID, 414906)
        XCTAssertEqual(link.kind, .movie)
        XCTAssertEqual(link.stream.host, "pub-1.r2.dev")
        XCTAssertEqual(link.stream.query, "X-Amz-Date=20261204T100000Z&sig=a+b/c")
    }

    func testSeriesAndArabicTitle() throws {
        let title = "الحلقة الأولى".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let url = URL(string: "qbb2://play?url=https%3A%2F%2Fpixeldrain.dev%2Fapi%2Ffile%2Fabc&title=\(title)&tmdb=1396&type=tv")!
        let link = try XCTUnwrap(PlayLink.parse(url))
        XCTAssertEqual(link.kind, .tv)
        XCTAssertEqual(link.title, "الحلقة الأولى")
        XCTAssertEqual(link.stream.absoluteString, "https://pixeldrain.dev/api/file/abc")
        XCTAssertEqual(PlayLink.parse(URL(string: "QBB2://PLAY?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=1&type=series")!)?.kind, .tv)
        XCTAssertEqual(PlayLink.parse(URL(string: "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=7&type=movie")!)?.title, "")
    }

    func testMalformedLinksAreIgnored() {
        let bad = [
            "https://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=1&type=movie",      // other scheme
            "qbb2://open?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=1&type=movie",       // other action
            "qbb2://play?tmdb=1&type=movie",                                       // no stream
            "qbb2://play?url=ftp%3A%2F%2Fa.com%2Fv.mkv&tmdb=1&type=movie",         // not http(s)
            "qbb2://play?url=magnet%3A%3Fxt%3Durn&tmdb=1&type=movie",              // torrent
            "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&type=movie",              // no TMDB id
            "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=abc&type=movie",     // id not a number
            "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=-3&type=movie",      // negative id
            "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=1&type=game",        // unknown type
            "qbb2://play?url=https%3A%2F%2Fa.com%2Fv.mkv&tmdb=1",                  // no type
            "qbb2://play?url=&tmdb=1&type=movie",                                  // empty stream
            "qbb2://play",
        ]
        for b in bad {
            XCTAssertNil(PlayLink.parse(URL(string: b)!), b)
        }
    }
}
