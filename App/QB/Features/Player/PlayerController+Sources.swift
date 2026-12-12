import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    // MARK: preparing

    func start(addons: [InstalledAddon], tmdb: TMDBClient) {
        didStart = true
        lastAddons = addons
        lastTMDB = tmdb
        if !watching {
            watching = true
            MainWatchdog.shared.onBlocked = { [weak self] ms in
                self?.note(self?.currentURL ?? URL(fileURLWithPath: "/"), "main thread blocked \(ms) ms")
            }
            MainWatchdog.shared.start()
        }
        task?.cancel()
        task = Task { [weak self] in await self?.prepare(addons: addons, tmdb: tmdb) }
    }

    /// The failure screen's way on, or back from the background with everything failed: a clean new round (no
    /// failure mark is kept from the round before: item 35).
    func retry(addons: [InstalledAddon], tmdb: TMDBClient) {
        stopEngine()
        fetchTask?.cancel()
        answered = []
        found = 0
        progress = 0
        quality = nil
        failures = [:]
        removed = []
        phase = .searching
        start(addons: addons, tmdb: tmdb)
    }

    func prepare(addons: [InstalledAddon], tmdb: TMDBClient) async {
        token = lock.begin()
        AudioSession.shared.activate()
        _ = await StreamCache.shared.start()
        guard !closed, !Task.isCancelled else { return }
        loadSegments(tmdb: tmdb)
        loadAdvisory(tmdb: tmdb)
        if let direct = request.direct {
            await prepareDirect(direct)
            return
        }
        let streamAddons = addons.filter { $0.manifest.hasStreams }
        guard !streamAddons.isEmpty else {
            phase = .noAddons
            return
        }
        phase = .searching
        let item = request.item
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        guard !Task.isCancelled else { return }
        let imdbSID = imdb.map { StremioID.make(imdb: $0, season: request.season, episode: request.episode) }
        let tmdbSID = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: request.season, episode: request.episode)
        loadSubtitles(addons: addons, type: type, ids: [imdbSID, tmdbSID].compactMap { $0 })
        // QBB2-16: SubSource first (his own key), beside the subtitle add-ons.
        loadSubSource(imdb: imdb)
        if subtitleSearches == 0 { subtitlesSearchDone = true }
        // Every add-on is asked with every id style it accepts (IMDb and TMDB): many Arabic titles have no IMDb id,
        // and some add-ons only know TMDB ids (item 39). Answers are merged; the same link twice counts once.
        var jobs: [(InstalledAddon, String)] = []
        for a in streamAddons {
            if let sid = imdbSID, a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)) }
            let explicitTMDB = (a.manifest.streamPrefixes ?? a.manifest.idPrefixes)?.contains { "tmdb:".hasPrefix($0) || $0.hasPrefix("tmdb") } ?? false
            if (explicitTMDB || imdbSID == nil), a.manifest.supportsStream(type: type, id: tmdbSID),
               a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                jobs.append((a, tmdbSID))
            }
        }
        guard !jobs.isEmpty else {
            phase = .noMatch
            return
        }
        collected = []
        addonOrder = []
        candidates = []
        answeredAddonIDs = []
        waitingForPick = false
        manualRound = false
        wordRule = SourceWordRule(PlaybackPrefs.shared.sourceChoice == .keyword ? PlaybackPrefs.shared.sourceWord : "")
        wordHits = [:]
        bingeFrom = continuingSource()
        probes = [:]
        measures = [:]
        measuring = []
        measureStarted = []
        firstFoundAt = nil
        measuringCount = 0
        tried = []
        tryLog = []
        demotedTiers = []
        sourceNumber = 1
        installed = false
        userTookOver = false
        answeredCount = 0
        addonsDone = false
        attempt = nil
        attemptNote = nil
        addonsAsked = jobs.count
        let total = jobs.count
        let client = PlaybackServices.addonClient
        // QBB2-14: torrent results only when he connected a debrid service (they are played through it).
        let torrents = DebridStore.shared.active != nil && !PlaybackPrefs.shared.hideTorrent
        fetchTask?.cancel()
        round += 1
        let thisRound = round
        fetchTask = Task { [weak self] in
            await withTaskGroup(of: (String, String, [AddonStream]).self) { group in
                for (addon, sid) in jobs {
                    // Each add-on has its own 10 s: one slow or broken add-on never holds the others (item 29).
                    group.addTask {
                        let s = (await QBLog.attempt("player", "client.streams", { try await client.streams(addon, type: type, id: sid, timeout: 10, torrents: torrents) })) ?? []
                        return (addon.manifest.name, addon.manifest.id, s)
                    }
                }
                for await result in group {
                    guard !Task.isCancelled else { return }
                    await self?.answer(result.0, result.2, of: total, round: thisRound, addonID: result.1)
                }
            }
            await self?.allAnswered(round: thisRound)
        }

        // QBB2-32: «أختار بنفسي»: the list opens by itself and fills as the add-ons answer; nothing opens until his
        // tap (pick(_:) takes it from there, the same as a pick on the preparing screen today).
        if PlaybackPrefs.shared.sourceChoice == .manual {
            manualRound = true
            waitingForPick = true
            note(URL(fileURLWithPath: "/source-choice"), "source choice: manual, waiting for his pick")
            return
        }
        if let b = bingeFrom { note(URL(fileURLWithPath: "/source-choice"), "next episode: same source as S\(b.season)E\(b.episode) first") }

        phase = .checking
        let start = PlaybackServices.resume.resume(key) ?? 0
        var fallback: (PlayerEngine, Int)?
        var chosen: (PlayerEngine, Int)?
        var afterFallback = 0
        // QBB2-14: one budget for all the tries (75 s), then the failure screen with its list of sources; the first
        // link gets 20 s, each one after it 12 s (was 25/25/15 each, with no total: 5-6 min on dead links).
        let budget = Date().addingTimeInterval(TryBudget.total)
        while !Task.isCancelled, !closed, !userTookOver {
            if budget.timeIntervalSinceNow <= 0 { break }
            guard let next = nextCandidate() else {
                if addonsDone && !probesPending { break }
                try? await Task.sleep(nanoseconds: 60_000_000)
                continue
            }
            let s = candidates[next]
            guard let limit = TryBudget.timeout(attempt: tried.count + 1, left: budget.timeIntervalSinceNow) else { break }
            tried.insert(s.url)
            sourceNumber = tried.count
            guard lock.beginSwitch(token, tried.count == 1 ? .preparing : .languageMismatch) else { break }
            attempt = s
            attemptNote = nil
            measuringCount = 0
            let raced = await openWithRace(s, index: next, at: start, timeout: limit)
            let outcome = raced.map { (engine: $0.engine, missing: $0.missing) }
            let won = raced?.index ?? next
            attempt = nil
            attemptNote = nil
            attemptLive = nil
            lock.endSwitch(token)
            // A 4K link that timed out: the other 4K links go to the end (the likeliest to time out too).
            // (A torrent the debrid service did not have ready says nothing about the other 4K links.)
            if outcome == nil, failures[s.url] == .slow, !LinkCheck.isMagnet(s.url), SourceTier.of(s.quality) == .uhd,
               !demotedTiers.contains(.uhd) {
                demotedTiers.insert(.uhd)
                candidates = SourceList.demote(candidates, tiers: demotedTiers, keep: tried)
                note(s.url, "4K slow: other 4K links moved last")
            }
            withAnimation(Motion.smoothOut(0.3)) {
                progress = min(0.95, max(progress, 0.45 + 0.5 * Double(tried.count) / Double(max(tried.count + 1, candidates.count))))
            }
            guard let o = outcome else {
                if fallback != nil { afterFallback += 1 }
                if fallback != nil && afterFallback >= 3 { break }
                continue
            }
            if o.missing {
                if fallback == nil { fallback = (o.engine, won) } else { discard(o.engine); afterFallback += 1 }
                if afterFallback >= 3 { break }
                continue
            }
            chosen = (o.engine, won)
            break
        }
        if chosen != nil, let f = fallback {
            discard(f.0)
            fallback = nil
        }
        if closed || Task.isCancelled || userTookOver {
            if let c = chosen { discard(c.0) }
            if let f = fallback { discard(f.0) }
            return
        }
        guard let pick = chosen ?? fallback else {
            withAnimation(Motion.fade) { progress = 1 }
            phase = candidates.isEmpty ? .noMatch : .failed
            return
        }
        if candidates.indices.contains(pick.1), handOff(candidates[pick.1].url) {
            discard(pick.0)
            return
        }
        install(pick.0, url: candidates.indices.contains(pick.1) ? candidates[pick.1].url : nil)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        guard !closed else { return }
        reveal()
    }

    /// One link (the website's open-in-app, or a download on the phone): same rules, behind the same screen.
    func prepareDirect(_ s: AddonStream) async {
        fetchTask?.cancel()
        round += 1
        collected = []
        addonOrder = []
        candidates = []
        probes = [:]
        tried = []
        tryLog = []
        sourceNumber = 1
        installed = false
        userTookOver = false
        addonsDone = true
        phase = .checking
        if !request.localSubtitles.isEmpty {
            addonSubtitles = request.localSubtitles
            buildSubtitles()
        }
        loadSubSource(imdb: nil)
        received(s.addonName, [s], done: 1, of: 1)
        tried.insert(s.url)
        guard lock.beginSwitch(token, .preparing) else { return }
        let start = PlaybackServices.resume.resume(key) ?? 0
        let o = await open(s, at: start, timeout: 25)
        lock.endSwitch(token)
        if closed || Task.isCancelled || userTookOver {
            if let o { discard(o.engine) }
            return
        }
        guard let o else {
            withAnimation(Motion.fade) { progress = 1 }
            phase = .failed
            return
        }
        if handOff(s.url) {
            discard(o.engine)
            return
        }
        install(o.engine, url: s.url)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        reveal()
    }

    /// The working link opens in his default outside player when he chose one and it is still installed.
    /// A file on the phone or a link the player cannot take stays in the app's own player.
    func handOff(_ url: URL) -> Bool {
        guard let p = ExternalPlayers.preferred else { return false }
        let link = resolvedURLs[url] ?? url
        guard ExternalPlayers.open(p, stream: link, subtitle: handOffSubtitle) else { return false }
        handedOff = true
        return true
    }

    /// The add-on subtitle chosen now, as a link an outside player can open. (QBB2-16: a SubSource file is not one.)
    var handOffSubtitle: URL? {
        if case .addon(let u) = subtitles.first(where: { $0.id == currentSubtitle })?.source, u.scheme != SubSource.scheme,
           let sc = u.scheme?.lowercased(), sc == "http" || sc == "https" { return u }
        return nil
    }

    /// QBB2-67: the playing film's link for an outside player: the source's resolved http(s) link. Nil for a
    /// downloaded film (a file on the phone), the phone's own inside server, or before a source plays.
    var externalLink: URL? {
        if request.direct?.url.isFileURL == true { return nil }
        guard let origin = engineOrigin ?? currentURL else { return nil }
        let link = resolvedURLs[origin] ?? origin
        guard !link.isFileURL, let sc = link.scheme?.lowercased(), sc == "http" || sc == "https" else { return nil }
        let host = link.host?.lowercased() ?? ""
        guard !host.isEmpty, host != "localhost", host != "127.0.0.1", host != "::1" else { return nil }
        return link
    }

    /// QBB2-67: «فتح في مشغّل آخر» from the controls: our film pauses at its second (saved), then the link (and the
    /// add-on subtitle chosen) goes to that player. The player here stays as it is, paused, for his return.
    @discardableResult
    func openExternally(_ p: ExternalPlayer) -> Bool {
        guard let link = externalLink else { return false }
        if isPlaying, let e = engine {
            isPlaying = false
            e.pause()
            stall.reset()
            buffering = false
        }
        savePosition(flush: true)
        return ExternalPlayers.open(p, stream: link, subtitle: handOffSubtitle)
    }

    func answer(_ name: String, _ streams: [AddonStream], of total: Int, round r: Int, addonID: String) {
        guard r == round else { return }
        answeredCount += 1
        answeredAddonIDs.insert(addonID)
        received(name, streams, done: answeredCount, of: total)
    }

    func allAnswered(round r: Int) {
        guard r == round else { return }
        addonsDone = true
        // QBB2-32: «أختار بنفسي» and nothing came: the same "no sources" screen as the automatic pick shows.
        if waitingForPick, candidates.isEmpty, !userTookOver {
            waitingForPick = false
            withAnimation(Motion.fade) { progress = 1 }
            phase = .noMatch
        }
    }

    /// The last episode's source, when this episode is the one right after it (the next-episode card, the end card,
    /// auto next, or the next one opened from the page). Not in «أختار بنفسي» (he picks there).
    func continuingSource() -> LastSource? {
        guard titleKind == .tv, PlaybackPrefs.shared.sourceChoice != .manual,
              let s = request.season, let e = request.episode,
              let last = Self.lastSources[showKey], last.isFollowed(by: s, e) else { return nil }
        return last
    }

    /// Kept for the next episode whenever a source of an episode starts playing (his pick or the automatic one).
    func rememberSource(_ url: URL?) {
        guard titleKind == .tv, let url, let s = request.season, let e = request.episode,
              let stream = candidates.first(where: { $0.url == url }) else { return }
        Self.lastSources[showKey] = LastSource(stream, season: s, episode: e)
    }

    /// The pick his preference makes before the usual one: the same release as the last episode, then his word.
    /// .automatic = no preference applies (the usual pick); .wait = still waiting (bounded) for the add-ons.
    func preferredCandidate() -> SourceChoiceDecision {
        guard !installed, let found = firstFoundAt else { return .automatic }
        let eligible = candidates.map { c -> Bool in
            if tried.contains(c.url) { return false }
            if case .some(.dead) = probes[c.url] { return false }
            return true
        }
        let waited = Date().timeIntervalSince(found)
        if let b = bingeFrom, let s = request.season, let e = request.episode {
            let d = SourceChoice.binge(candidates, eligible: eligible, last: b, season: s, episode: e,
                                       addonAnswered: answeredAddonIDs.contains(b.addonID), allAnswered: addonsDone, waited: waited)
            // QBB2-63: the last episode's release only while it fits «جودة البث» now (he may have lowered it since).
            if case .pick(let i) = d, !PlaybackPrefs.shared.data.allows(SourceTier.of(candidates[i].quality)) {
                // falls through to his word, then the setting's own order
            } else if d != .automatic {
                return d
            }
        }
        if !wordRule.isEmpty {
            return SourceChoice.keyword(candidates, eligible: eligible, rule: wordRule, allAnswered: addonsDone, waited: waited,
                                        matches: { c in
                                            if let hit = self.wordHits[c.url] { return hit }
                                            let hit = self.wordRule.matches(c)
                                            self.wordHits[c.url] = hit
                                            return hit
                                        })
        }
        return .automatic
    }

    func received(_ name: String, _ incoming: [AddonStream], done: Int, of total: Int) {
        // QBB2-14: "إخفاء روابط التورنت": torrent results and debrid resolve links are left out entirely.
        let streams = PlaybackPrefs.shared.hideTorrent ? incoming.filter { !LinkCheck.isTorrent($0.url) } : incoming
        collected += streams
        if let id = streams.first?.addonID, !addonOrder.contains(id) { addonOrder.append(id) }
        // Arabic dub first only changes the try order before the film starts (never switches a playing film).
        // QBB2-30: "HDR / Dolby أولاً" (off by default) lifts real-HDR sources (MP4 / HLS) before the 4K demote.
        let order = SourceList.tryOrder(SourceList.rows(collected, original: audioTarget, removed: removed), profile: PlaybackPrefs.shared.data)
        let hdrOrder = HDRFirst.order(order, on: hdrFirstActive, hdrEligible: true, original: audioTarget, contentTypes: probedTypes)
        let ranked = ArabicDubFirst.order(SourceList.demote(hdrOrder, tiers: demotedTiers),
                                          on: arabicDubFirst && !installed).map(\.stream)
        if installed {
            // After the start the order never changes (the one playing keeps its place); new links go last.
            let known = Set(candidates.map(\.url))
            candidates += ranked.filter { !known.contains($0.url) }
        } else {
            // The links already tried keep their place at the front (so `tried` and indexes stay right).
            let done = candidates.filter { tried.contains($0.url) }
            let doneSet = Set(done.map(\.url))
            candidates = done + ranked.filter { !doneSet.contains($0.url) }
        }
        refreshRows()
        if firstFoundAt == nil, !candidates.isEmpty { firstFoundAt = Date() }
        let toMeasure = measureSet()
        for c in candidates where probes[c.url] == nil { probe(c, measure: toMeasure.contains(c.url)) }
        // Links that became one of the best few after their plain check started are measured too.
        for c in candidates where toMeasure.contains(c.url) && !measureStarted.contains(c.url) { probe(c, measure: true) }
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) {
            if !streams.isEmpty && !answered.contains(name) { answered.append(name) }
            found = rows.count
            progress = max(progress, 0.45 * Double(done) / Double(max(1, total)))
        }
    }

    func refreshRows() {
        rows = SourceList.rows(candidates, original: audioTarget, removed: removed)
    }

    /// QBB2-30: the type the quick check read for one link, nil when not checked yet.
    func probedType(_ url: URL) -> String? { probeInfo[url]?.type }

    // MARK: quick checks (in parallel; they never hold the first link: item "fast start")

    /// The best link to open now. The first link opens at once, without waiting for its check (old QB's speed); a
    /// check that comes back dead stops it while it opens. Later links skip the ones known dead.
    func nextCandidate() -> Int? {
        var rankFirst: Int?
        for (i, c) in candidates.enumerated() where !tried.contains(c.url) {
            if case .some(.dead) = probes[c.url] { continue }
            rankFirst = i
            break
        }
        guard let rankFirst else { return nil }
        // QBB2-32: the same release as the last episode, then his word («فضّل كلمة»); nothing in time → as before.
        switch preferredCandidate() {
        case .pick(let i):
            measuringCount = 0
            if i != rankFirst { note(candidates[i].url, "picked by his source choice (rank first was #\(rankFirst + 1))") }
            return i
        case .wait:
            return nil
        case .automatic:
            break
        }
        // QBB2-30: with "HDR / Dolby أولاً" a real-HDR source at the front is tried as it is (the measured pick by
        // picture group would put a 1080p first on the balanced setting).
        if hdrFirstActive, HDRFirst.isRealHDR(candidates[rankFirst], contentType: probedType(candidates[rankFirst].url)) {
            return rankFirst
        }
        // QBB2-16: the highest picture whose link was measured fast enough for its bitrate; the first pick waits
        // up to 2.5 s for the measurements, then (or when nothing is fast enough) the rank order as before.
        guard SourcePick.enabled, let found = firstFoundAt else { return rankFirst }
        let pool = pickerPool()
        switch SourcePick.choose(pool.candidates, measures: pool.measures, pending: pool.pending, skip: pool.skip,
                                 profile: PlaybackPrefs.shared.data, filmSeconds: duration > 60 ? duration : nil,
                                 waited: Date().timeIntervalSince(found)) {
        case .pick(let i):
            measuringCount = 0
            if i != rankFirst { note(candidates[i].url, "picked by measure (rank first was #\(rankFirst + 1))") }
            return i
        case .wait:
            measuringCount = pool.pending.count
            return nil
        case .rankOrder:
            measuringCount = 0
            return rankFirst
        }
    }

    /// QBB2-16: links never measured: torrents, debrid resolve links (each request adds the torrent), not http.
    func measurable(_ s: AddonStream) -> Bool {
        guard let scheme = s.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !LinkCheck.isTorrent(s.url) && !LinkCheck.isDebridResolve(s.url) && !LinkCheck.isMagnet(s.url)
    }

    /// The candidates as the picker sees them. With "شغّل المدبلج العربي أول" on, only the Arabic-dub links are
    /// picked among while there are any (the language comes before the picture, as in the try order).
    func pickerPool() -> (candidates: [SourcePick.Candidate], measures: [Int: ProbeMeasure], pending: Set<Int>, skip: Set<Int>) {
        // (Also when his sound language is Arabic: an Arabic-dub 1080p beats a Turkish 4K.)
        let arabicOnly = (arabicDubFirst || audioTarget == "ar") && !installed
            && candidates.contains { SourceList.row($0).languages.contains("ar") }
        var list: [SourcePick.Candidate] = []
        var m: [Int: ProbeMeasure] = [:]
        var pending = Set<Int>()
        var skip = Set<Int>()
        for (i, c) in candidates.enumerated() {
            list.append(SourcePick.Candidate(tier: SourceTier.of(c.quality), host: c.url.host ?? "", measurable: measurable(c),
                                             size: c.videoSize ?? probeInfo[c.url]?.size ?? nil))
            if let x = measures[c.url] { m[i] = x }
            if measuring.contains(c.url) { pending.insert(i) }
            var out = tried.contains(c.url)
            if case .some(.dead) = probes[c.url] { out = true }
            if arabicOnly, !SourceList.row(c).languages.contains("ar") { out = true }
            if out { skip.insert(i) }
        }
        return (list, m, pending, skip)
    }

    /// The links to measure now (the best few of each picture group, two per host), never more than the budget.
    func measureSet() -> Set<URL> {
        guard SourcePick.enabled, !installed else { return [] }
        let budget = SourcePick.budget(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData)
        let left = budget.count - measureStarted.count
        guard left > 0 else { return [] }
        let open = candidates.filter { !tried.contains($0.url) && !measureStarted.contains($0.url) }
        let list = open.map { SourcePick.Candidate(tier: SourceTier.of($0.quality), host: $0.url.host ?? "",
                                                    measurable: measurable($0), size: $0.videoSize) }
        return Set(SourcePick.toMeasure(list, profile: PlaybackPrefs.shared.data, count: left).map { open[$0].url })
    }

    /// QBB2-16: the link raced beside one that shows no picture after 5 s: the picker's best other link (fast
    /// measured first), never a torrent or a debrid link.
    func raceCandidate(excluding url: URL) -> Int? {
        let pool = pickerPool()
        var skip = pool.skip
        for (i, c) in candidates.enumerated() where c.url == url || !measurable(c) { skip.insert(i) }
        if case .pick(let i) = SourcePick.choose(pool.candidates, measures: pool.measures, pending: [], skip: skip,
                                                 profile: PlaybackPrefs.shared.data, filmSeconds: nil, waited: 99) {
            return i
        }
        return candidates.indices.first { !skip.contains($0) }
    }

    /// QBB2-16: the try, and if it shows no picture after 5 s, the next good link opened beside it (muted, hidden);
    /// the first with a picture wins and the other is let go. A first link that fails before 5 s ends the try
    /// as before (the loop goes on to the next).
    func openWithRace(_ s: AddonStream, index: Int, at start: Double, timeout: TimeInterval) async
        -> (engine: PlayerEngine, missing: Bool, index: Int)? {
        final class Flag { var raced = false }
        let flag = Flag()
        return await withTaskGroup(of: (Int, (engine: PlayerEngine, missing: Bool)?).self,
                                   returning: ((engine: PlayerEngine, missing: Bool, index: Int)?).self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self else { return (index, nil) }
                return (index, await self.open(s, at: start, timeout: timeout, skippable: true))
            }
            group.addTask { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, !self.closed, !self.userTookOver, SourcePick.enabled,
                      !self.skipRequested, timeout > 8, let j = self.raceCandidate(excluding: s.url) else { return (-1, nil) }
                flag.raced = true
                let r = self.candidates[j]
                self.tried.insert(r.url)
                self.sourceNumber = self.tried.count
                self.note(r.url, "no picture after 5 s: opened beside it")
                return (j, await self.open(r, at: start, timeout: max(6, timeout - 5), racing: true))
            }
            // QBB2-19: a hard end for the whole try, whatever it waits on: past it both opens are cancelled and the
            // loop goes on to the next link (the try can never hold the screen on one source).
            let hard = TryBudget.hardLimit(timeout)
            group.addTask { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(hard * 1_000_000_000))
                return (-2, nil)
            }
            var winner: (engine: PlayerEngine, missing: Bool, index: Int)?
            var extra: [PlayerEngine] = []
            var finished = 0
            var stopping = false
            for await (i, o) in group {
                if i == -2 {
                    if !stopping, winner == nil, finished < 2 {
                        note(s.url, String(format: "hard limit %.0fs: let go", hard))
                        if !closed, !userTookOver, failures[s.url] == nil { failures[s.url] = .slow }
                    }
                    group.cancelAll()
                    continue
                }
                finished += 1
                if let o {
                    if winner == nil {
                        winner = (o.engine, o.missing, i)
                        stopping = true
                        group.cancelAll()
                    } else {
                        extra.append(o.engine)
                    }
                } else if i == index && !flag.raced {
                    stopping = true
                    group.cancelAll()
                }
                // Both opens are done: the hard-limit timer is let go too.
                if finished >= 2 {
                    stopping = true
                    group.cancelAll()
                }
            }
            extra.forEach { discard($0) }
            if let w = winner, w.index != index { note(candidates[w.index].url, "won the race") }
            return winner
        }
    }

    var probesPending: Bool {
        candidates.contains { c in
            guard !tried.contains(c.url) else { return false }
            if case .some(.pending) = probes[c.url] { return true }
            return false
        }
    }

    enum Probe: Equatable {
        case pending(Date), alive, dead, unknown
    }

    static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.timeoutIntervalForResource = 5
        c.httpMaximumConnectionsPerHost = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// QBB2-16: the measuring checks: two per host at most.
    static let measureSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.timeoutIntervalForResource = 5
        c.httpMaximumConnectionsPerHost = 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
}
