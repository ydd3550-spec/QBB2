import SwiftUI
import UIKit
import QBKit

/// QBB2-27 (item 68): Trakt sync with HIS OWN Trakt app. He enters its Client ID and Client Secret in إضافاتي; both
/// and the sign-in token are kept in the Keychain (this phone only) and never shown or logged. Sign-in is Trakt's
/// device code: he opens trakt.tv/activate and types the code. Each sync pulls what Trakt says he watched and marks
/// it here, then sends what he finished here that Trakt does not have. Nothing is ever removed on either side. It
/// syncs by itself when the app comes to the front (at most every 15 minutes).
@MainActor
final class TraktStore: ObservableObject {
    static let shared = TraktStore()

    enum Status: Equatable {
        case off
        case waiting(code: String, url: String)
        case connected
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var syncing = false
    /// The last thing that went wrong, said in one line on the Trakt card (nil when fine).
    @Published private(set) var problem: String?

    private var pollTask: Task<Void, Never>?
    private var started = false

    private enum Account {
        static let clientID = "trakt.clientID"
        static let secret = "trakt.clientSecret"
        static let token = "trakt.token"
    }

    private init() {
        status = token != nil ? .connected : .off
    }

    var hasClient: Bool { !(Keychain.read(Account.clientID) ?? "").isEmpty && !(Keychain.read(Account.secret) ?? "").isEmpty }
    var lastSync: Date? { ExtrasStore.shared.data.traktLastSync }

    private var token: Trakt.Token? {
        guard let s = Keychain.read(Account.token), let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Trakt.Token.self, from: d)
    }

    private func keep(_ t: Trakt.Token) {
        if let d = try? JSONEncoder().encode(t), let s = String(data: d, encoding: .utf8) { Keychain.write(s, Account.token) }
    }

    /// From the app delegate at launch: sync whenever the app comes to the front.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TraktStore.shared.autoSync() }
        }
    }

    func autoSync() {
        guard status == .connected, !syncing, Self.profileAllowed else { return }
        if let last = lastSync, Date().timeIntervalSince(last) < 15 * 60 { return }
        Task { await sync() }
    }

    // MARK: sign-in (device code)

    func connect(clientID raw: String, secret rawSecret: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { Keychain.write(id, Account.clientID) }
        if !secret.isEmpty { Keychain.write(secret, Account.secret) }
        guard let cid = Keychain.read(Account.clientID), !cid.isEmpty,
              let sec = Keychain.read(Account.secret), !sec.isEmpty else {
            problem = L("حط Client ID و Client Secret")
            return
        }
        problem = nil
        pollTask?.cancel()
        pollTask = Task { await self.signIn(clientID: cid, secret: sec) }
    }

    func cancelSignIn() {
        pollTask?.cancel()
        pollTask = nil
        status = token != nil ? .connected : .off
    }

    private func signIn(clientID: String, secret: String) async {
        let body = Trakt.json(["client_id": clientID])
        guard let req = Trakt.request("/oauth/device/code", method: "POST", clientID: clientID, body: body),
              let res = await send(req), res.1 == 200,
              let device = try? JSONDecoder().decode(Trakt.DeviceCode.self, from: res.0) else {
            problem = L("ما ضبط الربط. تأكد من المفتاح والنت.")
            status = .off
            return
        }
        status = .waiting(code: device.user_code, url: device.verification_url)
        var interval = max(1, device.interval)
        let end = Date().addingTimeInterval(TimeInterval(device.expires_in))
        while !Task.isCancelled, Date() < end {
            try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            let pollBody = Trakt.json(["code": device.device_code, "client_id": clientID, "client_secret": secret])
            guard let r = Trakt.request("/oauth/device/token", method: "POST", clientID: clientID, body: pollBody),
                  let res = await send(r) else { continue }
            switch Trakt.poll(status: res.1, data: res.0) {
            case .token(let t):
                keep(t)
                status = .connected
                problem = nil
                Haptics.success()
                await sync()
                return
            case .pending: continue
            case .slowDown: interval += 1
            case .denied:
                problem = L("رفضت الربط في Trakt")
                status = .off
                return
            case .expired:
                problem = L("انتهى وقت الرمز، جرّب الربط مرة ثانية")
                status = .off
                return
            case .failed:
                problem = L("Trakt ما قبل الربط. تأكد من Client Secret.")
                status = .off
                return
            }
        }
        if !Task.isCancelled {
            problem = L("انتهى وقت الرمز، جرّب الربط مرة ثانية")
            status = .off
        }
    }

    func disconnect() {
        pollTask?.cancel()
        Keychain.remove(Account.token)
        Keychain.remove(Account.clientID)
        Keychain.remove(Account.secret)
        ExtrasStore.shared.update(now: true) { $0.traktSynced = []; $0.traktLastSync = nil }
        status = .off
        problem = nil
    }

    // MARK: sync

    private func validToken(clientID: String, secret: String) async -> String? {
        guard let t = token else { return nil }
        guard t.needsRefresh() else { return t.access_token }
        let body = Trakt.json(["refresh_token": t.refresh_token, "client_id": clientID, "client_secret": secret,
                               "redirect_uri": Trakt.redirect, "grant_type": "refresh_token"])
        guard let r = Trakt.request("/oauth/token", method: "POST", clientID: clientID, body: body),
              let res = await send(r), res.1 == 200, let fresh = try? JSONDecoder().decode(Trakt.Token.self, from: res.0) else {
            // An access token past its end can no longer be used: sign in again.
            if t.expiresAt < Date() {
                Keychain.remove(Account.token)
                status = .off
                problem = L("انتهى ربط Trakt، اربطه مرة ثانية")
                return nil
            }
            return t.access_token
        }
        keep(fresh)
        return fresh.access_token
    }

    /// QBB2-28: Trakt (one account, in the Keychain) belongs to the default profile only; other profiles' histories
    /// are never pulled into it or pushed from it.
    static var profileAllowed: Bool { ProfileLocation.shared.activeID == ProfileBook.mainID }

    func sync() async {
        guard !syncing, Self.profileAllowed, let cid = Keychain.read(Account.clientID), let sec = Keychain.read(Account.secret) else { return }
        syncing = true
        defer { syncing = false }
        guard let access = await validToken(clientID: cid, secret: sec) else { return }
        guard let rm = Trakt.request("/sync/watched/movies", clientID: cid, token: access),
              let rs = Trakt.request("/sync/watched/shows", clientID: cid, token: access),
              let mres = await send(rm), let sres = await send(rs), mres.1 == 200, sres.1 == 200 else {
            problem = L("ما قدرنا نوصل Trakt، بنحاول مرة ثانية بعدين")
            return
        }
        let pulledMovies = Trakt.watchedMovies(mres.0)
        let pulledEpisodes = Trakt.watchedEpisodes(sres.0)

        // Cards for what is new here (poster and name from TMDB, at most 40 titles; the name from Trakt otherwise).
        let now = HistoryStore.shared.history
        let newMovies = Trakt.newMovies(pulledMovies, history: now)
        let newEpisodes = Trakt.newEpisodes(pulledEpisodes, history: now)
        var cards: [String: MediaItem] = [:]
        let tmdb = AppState.current?.tmdb ?? Services.tmdb(L10n.language)
        var asked = 0
        for m in newMovies where asked < 40 {
            asked += 1
            cards["movie-\(m.tmdbID)"] = (try? await tmdb.details(.movie, m.tmdbID, maxAge: Services.Age.details))?.item
        }
        for id in Set(newEpisodes.map(\.showTmdbID)) where asked < 40 {
            asked += 1
            cards["tv-\(id)"] = (try? await tmdb.details(.tv, id, maxAge: Services.Age.details))?.item
        }

        // Mark them, all at once, on the newest history (a film may have been saved while we waited).
        var h = HistoryStore.shared.history
        for m in Trakt.newMovies(pulledMovies, history: h) {
            let item = cards["movie-\(m.tmdbID)"] ?? MediaItem(tmdbID: m.tmdbID, kind: .movie, title: m.title)
            h.markWatched(item, at: m.at ?? Date())
        }
        for e in Trakt.newEpisodes(pulledEpisodes, history: h) {
            let item = cards["tv-\(e.showTmdbID)"] ?? MediaItem(tmdbID: e.showTmdbID, kind: .tv, title: e.showTitle)
            h.markEpisodes(item, season: e.season, episodes: [(number: e.episode, name: nil)], at: e.at ?? Date())
        }
        if h != HistoryStore.shared.history { HistoryStore.shared.restore(h) }

        var synced = ExtrasStore.shared.data.traktSynced
        for m in pulledMovies { synced.insert(PlaybackKey(tmdbID: m.tmdbID, kind: .movie).id) }
        for e in pulledEpisodes { synced.insert(e.key.id) }

        // Send what he finished here that Trakt does not have (never removes anything).
        let push = Trakt.toPush(HistoryStore.shared.history, synced: synced)
        if !push.isEmpty {
            if let r = Trakt.request("/sync/history", method: "POST", clientID: cid, token: access, body: Trakt.historyBody(push)),
               let res = await send(r), res.1 == 201 || res.1 == 200 {
                for e in push { synced.insert(e.key.id) }
            } else {
                problem = L("ما وصلت لـ Trakt، بنحاول بعدين")
            }
        }
        let finalSynced = synced
        ExtrasStore.shared.update(now: true) { $0.traktSynced = finalSynced; $0.traktLastSync = Date() }
        if push.isEmpty || finalSynced.isSuperset(of: Set(push.map(\.key.id))) { problem = nil }
    }

    /// Audit 6: through `HTTP` (any status passes: the callers read it); a transport failure is logged.
    private func send(_ r: URLRequest) async -> (Data, Int)? {
        do {
            let answer = try await HTTP.data(r, accept: 0...999)
            return (answer.data, answer.response?.statusCode ?? 0)
        } catch {
            QBLog.failure("trakt", r.url?.path ?? "request", error)
            return nil
        }
    }
}
