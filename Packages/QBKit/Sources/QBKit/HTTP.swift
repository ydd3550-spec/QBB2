import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Audit 6: the one small network helper for requests outside the TMDB / add-on / debrid clients.
/// It checks the HTTP status, turns every failure into an `AppError`, and decodes typed `Decodable` answers off the
/// main actor. The transport is injectable so tests never touch the network.
public enum HTTP {
    /// Sends one request and returns the body and the HTTP response (nil for a non-HTTP scheme).
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The shared system session.
    public static let live: Transport = { request in try await URLSession.shared.data(for: request) }

    /// The body of a 2xx answer (or of a non-HTTP answer). Throws `AppError`.
    /// - Parameter accept: the statuses taken as success; 200-299 by default (a range request passes `206...206`).
    public static func data(_ request: URLRequest, accept: ClosedRange<Int> = 200...299,
                            transport: Transport = live) async throws -> (data: Data, response: HTTPURLResponse?) {
        let answer: (Data, URLResponse)
        do {
            answer = try await transport(request)
        } catch {
            throw AppError(error)
        }
        let http = answer.1 as? HTTPURLResponse
        if let http, !accept.contains(http.statusCode) { throw AppError(status: http.statusCode) }
        return (answer.0, http)
    }

    /// A typed answer: the 2xx body decoded as `T`. Throws `AppError` (`.decoding` when the body does not match).
    public static func decode<T: Decodable>(_ type: T.Type, _ request: URLRequest, decoder: JSONDecoder = JSONDecoder(),
                                            transport: Transport = live) async throws -> T {
        let body = try await data(request, transport: transport).data
        do {
            return try decoder.decode(T.self, from: body)
        } catch {
            throw AppError.decoding
        }
    }

    /// A GET request with a timeout and optional headers.
    public static func get(_ url: URL, timeout: TimeInterval, headers: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }
}
