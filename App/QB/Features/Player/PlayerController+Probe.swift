import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    func probe(_ s: AddonStream, measure: Bool = false) {
        if LinkCheck.expired(s.url) {
            probes[s.url] = .dead
            removed.insert(s.url)
            return
        }
        guard let scheme = s.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            probes[s.url] = .unknown
            return
        }
        // QBB2-14: a debrid resolve link is not checked: each request makes the service add that torrent, and dozens
        // at once on one host draw rate limits. It is followed once, when it is opened.
        if LinkCheck.isDebridResolve(s.url) {
            probes[s.url] = .unknown
            return
        }
        let url = s.url
        let headers = s.headers
        let measureBytes = measure ? SourcePick.budget(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData).bytes : 0
        if measure {
            measureStarted.insert(url)
            measuring.insert(url)
        }
        let already = probes[url] != nil
        if !already { probes[url] = .pending(Date()) }
        let session = measure ? Self.measureSession : Self.probeSession
        Task { [weak self] in
            // QBB2-13: the same single quick request also reads the first 1 KB of the answer (off the main thread),
            // so a web page sent with a video-looking type (or a tiny error file) is skipped like a dead link.
            // QBB2-16: for the best few links it reads a little more and times the host (answer and speed).
            var h: LinkCheck.Head
            var ttfb: Int?
            var kbps: Double?
            if measure {
                let m = await LinkCheck.measure(url: url, headers: headers, session: session, timeout: 4, bytes: measureBytes)
                (h, ttfb, kbps) = (m.head, m.firstByteMs, m.kbps)
            } else {
                h = await LinkCheck.readHead(url: url, headers: headers, session: session, timeout: 4)
            }
            let status = h.status
            let type = h.contentType
            let size = h.size
            guard let self else { return }
            let verdict = LinkCheck.verdict(h, url: url)
            if measure {
                self.measuring.remove(url)
                self.measures[url] = ProbeMeasure(alive: verdict == .alive, firstByteMs: ttfb, kbps: kbps, size: size)
                self.note(url, "measure \(ttfb.map { "\($0) ms" } ?? "-") \(kbps.map { String(format: "%.0f kbit/s", $0) } ?? "-")")
                // A plain check of this link ran already (or still runs): that one gives the verdict.
                if already { return }
            }
            self.probeInfo[url] = (size, type)
            if verdict == .alive, let final = h.finalURL, final != url, final.scheme?.lowercased().hasPrefix("http") == true {
                self.resolvedURLs[url] = final
            }
            let page = verdict == .dead && LinkCheck.verdict(status: status, contentType: type) == .alive
            switch verdict {
            case .alive: self.probes[url] = .alive
            case .dead:
                // No connection at all is never "dead" (one network blip must not mark every source: item 35).
                guard NetPath.shared.online else { self.probes[url] = .unknown; return }
                self.note(url, "dead-check \(status.map(String.init) ?? "-") \(type ?? "-")")
                self.probes[url] = .dead
                if !self.tried.contains(url) {
                    self.removed.insert(url)
                    self.refreshRows()
                } else {
                    self.failures[url] = page ? .notVideo : Self.failure(status: status, type: type)
                }
            case .unknown: self.probes[url] = .unknown
            }
        }
    }

    static func failure(status: Int?, type: String?) -> SourceFailure {
        let t = (type ?? "").lowercased()
        if t.hasPrefix("text/html") || t.hasPrefix("application/json") { return .notVideo }
        if let s = status, s >= 400 { return .refused }
        return .broken
    }
}
