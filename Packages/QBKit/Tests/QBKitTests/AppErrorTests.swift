import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import QBKit

/// Audit 6: every module error maps to one `AppError`, and `HTTP` turns statuses and transport failures into it.
final class AppErrorTests: XCTestCase {
    func testTMDBErrorsMap() {
        XCTAssertEqual(AppError(TMDBError.missingKey), .missingKey)
        XCTAssertEqual(AppError(TMDBError.offline), .offline)
        XCTAssertEqual(AppError(TMDBError.decoding), .decoding)
        XCTAssertEqual(AppError(TMDBError.http(401)), .badKey)
        XCTAssertEqual(AppError(TMDBError.http(404)), .notFound)
        XCTAssertEqual(AppError(TMDBError.http(429)), .rateLimited)
        XCTAssertEqual(AppError(TMDBError.http(500)), .http(500))
    }

    func testAddonAndSubSourceErrorsMap() {
        XCTAssertEqual(AppError(AddonError.badLink), .badLink)
        XCTAssertEqual(AppError(AddonError.unreachable), .unreachable)
        XCTAssertEqual(AppError(AddonError.notManifest), .notManifest)
        XCTAssertEqual(AppError(AddonError.noStreams), .noStreams)
        XCTAssertEqual(AppError(AddonError.duplicate), .duplicate)
        XCTAssertEqual(AppError(SubSource.Failure.noKey), .missingKey)
        XCTAssertEqual(AppError(SubSource.Failure.badKey), .badKey)
        XCTAssertEqual(AppError(SubSource.Failure.rateLimited), .rateLimited)
        XCTAssertEqual(AppError(SubSource.Failure.unreachable), .unreachable)
        XCTAssertEqual(AppError(SubSource.Failure.noFileForEpisode), .notFound)
    }

    func testSystemErrorsMap() {
        XCTAssertEqual(AppError(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(AppError(URLError(.timedOut)), .unreachable)
        XCTAssertEqual(AppError(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(AppError(CancellationError()), .cancelled)
        XCTAssertEqual(AppError(ZipReader.ZipError.broken), .broken)
        XCTAssertEqual(AppError(Inflate.InflateError.broken), .broken)
        XCTAssertEqual(AppError(AppError.rateLimited), .rateLimited)
        XCTAssertFalse(AppError.cancelled.isReportable)
        XCTAssertTrue(AppError.offline.isReportable)
    }

    func testDecodingErrorMaps() {
        let error: Error
        do {
            _ = try JSONDecoder().decode([Int].self, from: Data("{}".utf8))
            return XCTFail("decoding an object as an array must fail")
        } catch let e {
            error = e
        }
        XCTAssertEqual(AppError(error), .decoding)
    }

    // MARK: HTTP

    private static func transport(status: Int, body: String) -> HTTP.Transport {
        { request in
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
    }

    private struct Sample: Decodable, Equatable { let value: Int }

    private let request = HTTP.get(URL(fileURLWithPath: "/sample"), timeout: 5, headers: ["Accept": "*/*"])

    func testHTTPDecodesATypedAnswer() async throws {
        let sample = try await HTTP.decode(Sample.self, request, transport: Self.transport(status: 200, body: #"{"value":7}"#))
        XCTAssertEqual(sample, Sample(value: 7))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "*/*")
        XCTAssertEqual(request.timeoutInterval, 5)
    }

    func testHTTPStatusBecomesAppError() async {
        for (status, expected) in [(401, AppError.badKey), (404, .notFound), (429, .rateLimited), (503, .http(503))] {
            do {
                _ = try await HTTP.data(request, transport: Self.transport(status: status, body: ""))
                XCTFail("status \(status) must throw")
            } catch {
                XCTAssertEqual(error as? AppError, expected)
            }
        }
    }

    func testHTTPAcceptsACustomRange() async throws {
        let answer = try await HTTP.data(request, accept: 206...206, transport: Self.transport(status: 206, body: "ab"))
        XCTAssertEqual(answer.data, Data("ab".utf8))
        XCTAssertEqual(answer.response?.statusCode, 206)
        do {
            _ = try await HTTP.data(request, accept: 206...206, transport: Self.transport(status: 200, body: "ab"))
            XCTFail("a 200 must not pass a 206-only request")
        } catch {
            XCTAssertEqual(error as? AppError, .http(200))
        }
    }

    func testHTTPTransportFailureAndBadBody() async {
        let offline: HTTP.Transport = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await HTTP.data(request, transport: offline)
            XCTFail("offline must throw")
        } catch {
            XCTAssertEqual(error as? AppError, .offline)
        }
        do {
            _ = try await HTTP.decode(Sample.self, request, transport: Self.transport(status: 200, body: "not json"))
            XCTFail("a bad body must throw")
        } catch {
            XCTAssertEqual(error as? AppError, .decoding)
        }
    }

    // MARK: Cinemeta

    func testCinemetaReadsMixedTypes() throws {
        let json = #"""
        {"meta":{"imdbRating":"8.36","awards":"Won 4 Oscars.","videos":[
          {"season":1,"episode":2,"thumbnail":"https://img/1-2.jpg"},
          {"season":"2","number":5,"thumbnail":"https://img/2-5.jpg"},
          {"season":1,"episode":"3","number":9,"thumbnail":"https://img/1-9.jpg"},
          {"season":1,"episode":4,"thumbnail":"file:///local.jpg"},
          {"season":1,"episode":5},
          42
        ]}}
        """#
        let answer = try JSONDecoder().decode(CinemetaResponse.self, from: Data(json.utf8))
        XCTAssertEqual(answer.rating, "8.4")
        XCTAssertEqual(answer.meta?.awards, "Won 4 Oscars.")
        XCTAssertEqual(answer.thumbs.count, 3)
        XCTAssertEqual(answer.thumbs["1:2"]?.absoluteString, "https://img/1-2.jpg")
        XCTAssertEqual(answer.thumbs["2:5"]?.absoluteString, "https://img/2-5.jpg")
        // A numeric `number` wins over an `episode` written as text (the order the app always used).
        XCTAssertEqual(answer.thumbs["1:9"]?.absoluteString, "https://img/1-9.jpg")
        XCTAssertNil(answer.thumbs["1:4"])
    }

    func testCinemetaRatingEdgeCases() throws {
        func rating(_ json: String) throws -> String? {
            try JSONDecoder().decode(CinemetaResponse.self, from: Data(json.utf8)).rating
        }
        XCTAssertEqual(try rating(#"{"meta":{"imdbRating":7.26}}"#), "7.3")
        XCTAssertNil(try rating(#"{"meta":{"imdbRating":"0"}}"#))
        XCTAssertNil(try rating(#"{"meta":{"imdbRating":"n/a"}}"#))
        XCTAssertNil(try rating(#"{"meta":{}}"#))
        XCTAssertNil(try rating(#"{}"#))
        XCTAssertEqual(CinemetaResponse.url(imdbID: "tt0111161", movie: true)?.absoluteString,
                       "https://v3-cinemeta.strem.io/meta/movie/tt0111161.json")
        XCTAssertNil(CinemetaResponse.url(imdbID: "12", movie: false))
    }

    func testAppStoreLookupArtwork() throws {
        let both = #"{"results":[{"artworkUrl100":"https://a/100.png","artworkUrl60":"https://a/60.png"}]}"#
        let small = #"{"results":[{"artworkUrl60":"https://a/60.png"}]}"#
        XCTAssertEqual(try JSONDecoder().decode(AppStoreLookup.self, from: Data(both.utf8)).artwork, "https://a/100.png")
        XCTAssertEqual(try JSONDecoder().decode(AppStoreLookup.self, from: Data(small.utf8)).artwork, "https://a/60.png")
        XCTAssertNil(try JSONDecoder().decode(AppStoreLookup.self, from: Data(#"{"results":[]}"#.utf8)).artwork)
    }
}
