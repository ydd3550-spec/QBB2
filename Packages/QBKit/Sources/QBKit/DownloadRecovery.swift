import Foundation

// QBB2-46: downloads that never hang at 99% and never quietly start again from 0. Pure rules, tested on Linux:
// - why a stopped download stopped (shown on its row, so a stop is never a silent "متوقف"),
// - when going back to byte 0 is fine by itself and when he must say so,
// - what the system's resume data holds (how far it got, which link it continues from) and how to point it back at
//   the add-on's own link when the final (debrid) link has expired,
// - a 416 answer that only means "you already have every byte",
// - picking the same file again after a link refresh.

/// Why a download shows as stopped (nil: nothing to say, e.g. records saved before QBB2-46).
public enum DownloadProblem: String, Codable, Sendable, Equatable {
    /// The link stopped answering (401/403/404/410): a tap finds a fresh link for the same file.
    case linkExpired
    /// The host cannot continue from where it stopped: a tap starts the file again from 0 (he decides).
    case cantContinue
    case noSpace
    /// The host sent a page or a playlist, not a film file.
    case notVideo
    /// Tried again by itself several times without luck: a tap tries again from the same point.
    case failed

    public init(_ failure: DownloadFailure) {
        switch failure {
        case .refused: self = .linkExpired
        case .badResume: self = .cantContinue
        case .noSpace: self = .noSpace
        case .notVideo: self = .notVideo
        case .network, .server, .other, .cancelled: self = .failed
        }
    }
}

/// When starting a file again from byte 0 may happen by itself.
public enum DownloadRestart {
    /// Up to this much is cheap to fetch again (and a tiny share of a big film).
    public static let freeBytes: Int64 = 64 * 1_048_576

    /// True when going back to 0 loses little: nothing yet, under `freeBytes`, or under 5% of a known size. Anything
    /// more stops with `.cantContinue` and waits for his tap.
    public static func allowedSilently(written: Int64, total: Int64) -> Bool {
        if written <= 0 || written < freeBytes { return true }
        if total > 0 && Double(written) < 0.05 * Double(total) { return true }
        return false
    }
}

/// The system's resume data (a property list made by URLSession on a cut, a pause or a cancel).
public struct DownloadResumeData: Equatable, Sendable {
    public static let bytesKey = "NSURLSessionResumeBytesReceived"
    public static let currentRequestKey = "NSURLSessionResumeCurrentRequest"
    public static let originalRequestKey = "NSURLSessionResumeOriginalRequest"
    public static let downloadURLKey = "NSURLSessionDownloadURL"
    public static let tempFileKey = "NSURLSessionResumeInfoTempFileName"
    public static let localPathKey = "NSURLSessionResumeInfoLocalPath"

    /// Bytes already in the system's partial file.
    public let bytes: Int64
    /// The partial file's name (the system keeps it in its own folder), when the data says.
    public let tempFileName: String?
    /// The link it continues from.
    public let downloadURL: String?
    public let hasOriginalRequest: Bool
    /// True when the link it continues from is a different one (a redirect) than the add-on's link.
    public let continuesFromRedirect: Bool

    /// nil when the data is not a property-list dictionary (then it is used as is and never changed).
    public init?(_ data: Data) {
        guard let dict = Self.dictionary(data) else { return nil }
        if let n = dict[Self.bytesKey] as? Int64 { bytes = n }
        else if let n = dict[Self.bytesKey] as? Int { bytes = Int64(n) }
        else if let n = dict[Self.bytesKey] as? NSNumber { bytes = n.int64Value }
        else { bytes = 0 }
        if let name = dict[Self.tempFileKey] as? String, !name.isEmpty {
            tempFileName = name
        } else if let path = dict[Self.localPathKey] as? String, !path.isEmpty {
            tempFileName = (path as NSString).lastPathComponent
        } else {
            tempFileName = nil
        }
        downloadURL = dict[Self.downloadURLKey] as? String
        let original = dict[Self.originalRequestKey] as? Data
        let current = dict[Self.currentRequestKey] as? Data
        hasOriginalRequest = original != nil
        continuesFromRedirect = original != nil && current != nil && original != current
    }

    static func dictionary(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    /// The same resume point, continued from the add-on's own link (which redirects to a fresh final link) instead of
    /// the final link it had reached, which may have expired. Bytes, partial file and validators (ETag/date) stay, so
    /// the host still only sends the rest when it is the same file (and the whole file again when it is not).
    /// nil when nothing would change or the data cannot be read.
    public static func pointedAtOriginal(_ data: Data, originalURL: URL?) -> Data? {
        guard var dict = dictionary(data), let original = dict[originalRequestKey] as? Data else { return nil }
        let current = dict[currentRequestKey] as? Data
        let urlString = originalURL?.absoluteString
        let urlChanges = urlString != nil && (dict[downloadURLKey] as? String) != urlString
        guard current != original || urlChanges else { return nil }
        dict[currentRequestKey] = original
        if let urlString { dict[downloadURLKey] = urlString }
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }
}

/// A finished download whose last answer was lost: the system already holds every byte.
public enum DownloadComplete {
    /// True when the resume point already holds the whole file of `total` bytes (known from the host's size).
    public static func alreadyWhole(resumeBytes: Int64, total: Int64) -> Bool {
        total > 0 && resumeBytes >= total
    }

    /// The full size from a 416 answer's Content-Range ("bytes */12345"); nil when it does not say.
    public static func sizeFrom416(contentRange: String?) -> Int64? {
        guard let raw = contentRange?.trimmingCharacters(in: .whitespaces).lowercased(),
              raw.hasPrefix("bytes"), let slash = raw.lastIndex(of: "/") else { return nil }
        let n = raw[raw.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        guard let v = Int64(n), v > 0 else { return nil }
        return v
    }
}

/// After a link refresh: the same file again when the add-on still lists it, else the same quality.
public enum DownloadLinkRefresh {
    public struct Candidate: Equatable, Sendable {
        public let fileName: String?
        public let quality: String?
        public init(fileName: String?, quality: String?) { self.fileName = fileName; self.quality = quality }
    }

    /// The quality part of a saved label ("1080p · 2.1 GB · Torrentio" → "1080p").
    public static func quality(fromLabel label: String?) -> String? {
        guard let first = label?.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespaces),
              !first.isEmpty else { return nil }
        return first
    }

    /// Index of the candidate to use (nil: none fits; the list is in ranked order, best first).
    public static func pick(_ candidates: [Candidate], oldFileName: String?, oldQuality: String?) -> Int? {
        func norm(_ s: String?) -> String? {
            guard let s = s?.removingPercentEncoding ?? s else { return nil }
            let t = s.trimmingCharacters(in: .whitespaces).lowercased()
            return t.count >= 5 ? t : nil
        }
        if let old = norm(oldFileName), let i = candidates.firstIndex(where: { norm($0.fileName) == old }) { return i }
        if let q = oldQuality?.lowercased(), let i = candidates.firstIndex(where: { $0.quality?.lowercased() == q }) { return i }
        return nil
    }
}

extension DownloadFile {
    /// True when the first bytes are an HLS playlist (#EXTM3U) or a DASH manifest: a list of pieces, not a film.
    public static func looksLikePlaylist(_ head: Data) -> Bool {
        var text = String(decoding: head.prefix(512), as: UTF8.self)
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("#EXTM3U") || (t.hasPrefix("<?xml") && t.contains("<MPD")) || t.hasPrefix("<MPD")
    }

    /// True for a streaming playlist link (HLS/DASH): it cannot be saved as one file.
    public static func isPlaylistLink(_ url: URL, contentType: String? = nil) -> Bool {
        let ext = url.pathExtension.lowercased()
        let t = (contentType ?? "").lowercased()
        return ["m3u8", "m3u", "mpd"].contains(ext) || t.contains("mpegurl") || t.contains("dash+xml")
    }
}
