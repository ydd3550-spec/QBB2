import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    /// The next episode of this series, when there is one (the end card, and QBB2-16's "الحلقة الجاية"): the same
    /// season's next one, else the first of the next season; none after the last episode.
    var nextEpisode: (season: Int, episode: Int)? {
        guard request.item.kind == .tv, let s = request.season, let e = request.episode else { return nil }
        let seasons = (request.details?.seasons ?? []).map { (number: $0.number, episodes: $0.episodeCount) }
        return NextEpisodePrompt.next(season: s, episode: e, seasons: seasons)
    }

    // MARK: QBB2-16: intro, recap and credits (TheIntroDB, then IntroDB)

    /// Answers kept for this launch, per film / episode (a replay or a resume asks nothing again).
    static var segmentCache: [String: EpisodeSegments] = [:]

    nonisolated static let segmentSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 5
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Asked beside the film, never before it: both free services at once (5 s each); nothing found or no answer
    /// leaves the buttons hidden (many Turkish series have no entries yet).
    func loadSegments(tmdb: TMDBClient) {
        let item = request.item, season = request.season, episode = request.episode
        Task { [weak self] in
            guard let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID), imdb.hasPrefix("tt") else { return }
            let key = "\(imdb)-\(season ?? -1)-\(episode ?? -1)"
            if let saved = PlayerController.segmentCache[key] {
                if !saved.isEmpty, let self, !self.closed { self.segments = saved }
                return
            }
            async let first = PlayerController.fetchSegments(SegmentAPI.theIntroDB(imdb: imdb, season: season, episode: episode),
                                                             parse: { SegmentAPI.parseTheIntroDB($0) })
            async let second = PlayerController.fetchSegments(SegmentAPI.introDB(imdb: imdb, season: season, episode: episode),
                                                              parse: { SegmentAPI.parseIntroDB($0) })
            let a = await first, b = await second
            let merged = EpisodeSegments.merge(a.segments, b.segments)
            // Kept only when both answered (a dropped connection is asked again next time).
            if a.answered && b.answered { PlayerController.segmentCache[key] = merged }
            guard let self, !self.closed, !merged.isEmpty else { return }
            self.segments = merged
            self.note(URL(fileURLWithPath: "/segments"), "segments: intro=\(merged.intro.count) recap=\(merged.recap.count) credits=\(merged.credits.count)")
        }
    }

    nonisolated static func fetchSegments(_ url: URL?, parse: @escaping @Sendable (Data) -> EpisodeSegments?) async
        -> (answered: Bool, segments: EpisodeSegments?) {
        guard let url else { return (true, nil) }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let result = try? await segmentSession.data(for: req) else { return (false, nil) }
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return (true, nil) }
        return (true, parse(result.0))
    }

    // MARK: QBB2-31: content advisory

    /// Asked beside the film while it prepares, once per player (a retry asks nothing again). Never waited on by
    /// playback: 3 s per request, cached 30 days per IMDb id. The age rating comes from the title's details
    /// (already loaded when Play was pressed on the details page; read off the main thread otherwise).
    func loadAdvisory(tmdb: TMDBClient) {
        guard advisoryTask == nil, PlaybackPrefs.shared.startAdvisory else { return }
        let item = request.item
        let known = request.details?.certification
        let haveDetails = request.details != nil
        advisoryTask = Task { [weak self] in
            async let guide = PlayerController.guideRows(tmdb: tmdb, kind: item.kind, id: item.tmdbID)
            async let rating = PlayerController.certification(tmdb: tmdb, kind: item.kind, id: item.tmdbID,
                                                              known: known, haveDetails: haveDetails)
            let rows = await guide
            let cert = await rating
            guard let self, !self.closed else { return }
            self.advisoryRows = rows
            self.advisoryRating = cert
            self.advisoryDone = true
            self.note(URL(fileURLWithPath: "/advisory"), "advisory: rating=\(cert ?? "-") rows=\(rows.map { String($0.count) } ?? "none")")
        }
    }

    nonisolated static func guideRows(tmdb: TMDBClient, kind: MediaKind, id: Int) async -> [AdvisoryRow]? {
        guard let imdb = try? await tmdb.imdbID(kind, id), imdb.hasPrefix("tt"), !Task.isCancelled else { return nil }
        return await ParentsGuideProvider.rows(imdb: imdb)
    }

    nonisolated static func certification(tmdb: TMDBClient, kind: MediaKind, id: Int, known: String?,
                                                  haveDetails: Bool) async -> String? {
        if haveDetails { return known }
        if let c = tmdb.cachedDetails(kind, id) { return c.certification }
        return (try? await tmdb.details(kind, id, maxAge: Services.Age.details))?.certification
    }

    /// The card's content: the age rating and IMDb's rows, waiting up to `wait` seconds when they are not in yet.
    /// Nil when there is nothing to show.
    func advisory(wait: Double) async -> ContentAdvisory? {
        var waited = 0.0
        while !advisoryDone, advisoryTask != nil, waited < wait, !closed {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 0.1
        }
        let card = ContentAdvisory(rating: advisoryRating ?? request.details?.certification, rows: advisoryRows ?? [])
        return card.isEmpty ? nil : card
    }
}
