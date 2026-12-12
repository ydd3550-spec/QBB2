import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Audit 6: one error type for everything the app shows or logs. Every module keeps its own error (`TMDBError`,
/// `AddonError`, `SubSource.Failure`, `ZipReader.ZipError`, `Inflate.InflateError`, `URLError`, `DecodingError`)
/// and `AppError(error)` maps any of them to one of these cases, so a single switch picks the message.
public enum AppError: Error, Equatable, Sendable {
    /// No internet connection.
    case offline
    /// A key the request needs is missing (TMDB key not in this build, no SubSource key).
    case missingKey
    /// The key was refused (HTTP 401 / 403, SubSource bad key).
    case badKey
    /// Too many requests (HTTP 429).
    case rateLimited
    /// The server did not answer (timeout, host not found, TLS failure).
    case unreachable
    /// The thing asked for does not exist (HTTP 404, no file for the episode).
    case notFound
    /// Any other HTTP status outside 200-299.
    case http(Int)
    /// The answer came back but could not be read.
    case decoding
    /// The text is not a link (add-ons).
    case badLink
    /// It answered, but not with an add-on manifest.
    case notManifest
    /// An add-on without playback (kept for old callers).
    case noStreams
    /// Already in the list (kept for old callers).
    case duplicate
    /// A file (zip, deflate stream) is damaged or in a format the app cannot read.
    case broken
    /// The task was cancelled (not a failure to show).
    case cancelled
    /// Anything else.
    case unknown

    /// Maps any error to the one app error.
    public init(_ error: Error) {
        switch error {
        case let e as AppError: self = e
        case let e as TMDBError: self = AppError(tmdb: e)
        case let e as AddonError: self = AppError(addon: e)
        case let e as SubSource.Failure: self = AppError(subSource: e)
        case is ZipReader.ZipError, is Inflate.InflateError: self = .broken
        case is DecodingError: self = .decoding
        case is CancellationError: self = .cancelled
        case let e as URLError: self = AppError(url: e)
        default: self = .unknown
        }
    }

    /// An HTTP status outside 200-299, as an app error.
    public init(status: Int) {
        switch status {
        case 401, 403: self = .badKey
        case 404: self = .notFound
        case 429: self = .rateLimited
        default: self = .http(status)
        }
    }

    private init(tmdb e: TMDBError) {
        switch e {
        case .missingKey: self = .missingKey
        case .offline: self = .offline
        case .decoding: self = .decoding
        case .http(let code): self = AppError(status: code)
        }
    }

    private init(addon e: AddonError) {
        switch e {
        case .badLink: self = .badLink
        case .unreachable: self = .unreachable
        case .notManifest: self = .notManifest
        case .noStreams: self = .noStreams
        case .duplicate: self = .duplicate
        }
    }

    private init(subSource e: SubSource.Failure) {
        switch e {
        case .noKey: self = .missingKey
        case .badKey: self = .badKey
        case .rateLimited: self = .rateLimited
        case .unreachable: self = .unreachable
        case .notFound, .noFileForEpisode: self = .notFound
        }
    }

    private init(url e: URLError) {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        case .cancelled:
            self = .cancelled
        case .cannotDecodeContentData, .cannotDecodeRawData, .cannotParseResponse, .badServerResponse:
            self = .decoding
        default:
            self = .unreachable
        }
    }

    /// True for a failure worth logging (a cancelled task is not).
    public var isReportable: Bool { self != .cancelled }
}
