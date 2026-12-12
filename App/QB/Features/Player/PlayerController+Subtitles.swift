import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    /// Sound tracks with clean names and the file's own subtitles, re-read whenever the engine says they changed.
    func readTracks() {
        guard let e = engine else { return }
        let pairs = e.audioTracks.map { ($0.id, $0.name) }
        let labels = TrackName.labels(pairs.map { $0.1 }, clean: TrackName.audio, fallback: { L("صوت %@", "\($0)") })
        let tracks = zip(pairs, labels).map { AudioTrack(id: $0.0.0, name: $0.1, lang: TrackName.language(in: $0.0.1)) }
        if tracks != audioTracks { audioTracks = tracks }
        if currentAudio != e.currentAudio { currentAudio = e.currentAudio }
        buildSubtitles()
    }

    func loadSubtitles(addons: [InstalledAddon], type: String, ids: [String], extra: [String: String] = [:]) {
        subtitleAddons = addons
        subtitleType = type
        subtitleIDs = ids
        let jobs: [(InstalledAddon, String)] = addons.flatMap { a in
            ids.filter { a.manifest.supportsSubtitles(type: type, id: $0) }.prefix(extra.isEmpty ? 2 : 1).map { (a, $0) }
        }
        guard !jobs.isEmpty else { return }
        let client = PlaybackServices.addonClient
        let previous = subtitleTask
        subtitleSearchStarted()
        subtitleTask = Task { [weak self] in
            defer { self?.subtitleSearchEnded() }
            await withTaskGroup(of: [AddonSubtitle].self) { group in
                for (a, id) in jobs {
                    group.addTask { (await QBLog.attempt("subs", "client.subtitles", { try await client.subtitles(a, type: type, id: id, extra: extra, timeout: 12) })) ?? [] }
                }
                for await list in group {
                    guard !Task.isCancelled, let self else { return }
                    // Shown as they come (a slow add-on never holds the rest); the same file once.
                    let known = Set(self.addonSubtitles.map(\.url))
                    let fresh = list.filter { !known.contains($0.url) }
                    if !fresh.isEmpty {
                        // Files matched to this exact file (hash) go first in their language.
                        self.addonSubtitles = extra.isEmpty ? self.addonSubtitles + fresh : fresh + self.addonSubtitles
                        self.buildSubtitles()
                    }
                }
            }
            _ = previous
        }
    }

    func subtitleSearchStarted() { subtitleSearches += 1 }

    func subtitleSearchEnded() {
        subtitleSearches = max(0, subtitleSearches - 1)
        if subtitleSearches == 0, !subtitlesSearchDone { subtitlesSearchDone = true }
    }

    // MARK: QBB2-16: SubSource

    /// This episode counted from the series' first one (many Turkish releases number them that way).
    var absoluteEpisode: Int? {
        guard let s = request.season, let e = request.episode else { return nil }
        let before = (request.details?.seasons ?? []).filter { $0.number >= 1 && $0.number < s }.reduce(0) { $0 + $1.episodeCount }
        return before + e
    }

    var subtitleFolder: URL {
        SubtitleProviderStore.cache.folder(kind: titleKind, tmdb: titleID, season: request.season, episode: request.episode)
    }

    /// SubSource's files for this film / episode (Arabic, English, Turkish), listed only: a file downloads when he
    /// picks it or the automatic pick turns it on. The list is kept on the phone for 7 days (a replay or a resume
    /// asks nothing again).
    func loadSubSource(imdb: String?) {
        guard let client = SubtitleProviderStore.shared.subsource else { return }
        let folder = subtitleFolder
        if let saved = SubtitleProviderStore.cache.list(provider: SubSource.providerID, in: folder) {
            addSubSource(saved)
            return
        }
        let item = request.item
        // His titles: the original (Turkish) one, and the shown one when it is written in Latin letters.
        var titles = [item.originalTitle]
        if item.title.range(of: "[A-Za-z]", options: .regularExpression) != nil { titles.append(item.title) }
        titles = titles.filter { !$0.isEmpty }
        let year = item.year.flatMap { Int($0) }
        let kind = item.kind
        let season = request.season, episode = request.episode, absolute = absoluteEpisode
        subtitleSearchStarted()
        Task { [weak self] in
            let found: [AddonSubtitle]?
            do {
                found = try await client.find(imdb: imdb, titles: titles, year: year, kind: kind, season: season, episode: episode,
                                              absolute: absolute, languages: ["ar", "en", "tr"])
            } catch {
                found = nil
                NSLog("[QB subs] SubSource: %@", "\(error)")
            }
            guard let self else { return }
            defer { self.subtitleSearchEnded() }
            guard !self.closed, let found else { return }
            SubtitleProviderStore.cache.saveList(found, provider: SubSource.providerID, in: folder)
            self.addSubSource(found)
        }
    }

    func addSubSource(_ list: [AddonSubtitle]) {
        let known = Set(addonSubtitles.map(\.url))
        let fresh = list.filter { !known.contains($0.url) }
        let ar = list.filter { $0.languageCode == "ar" }.count
        note(URL(fileURLWithPath: "/subsource"), "subs: subsource ar=\(ar) all=\(list.count)")
        guard !fresh.isEmpty else { return }
        // SubSource first (its Arabic files at the top of the Arabic folder).
        addonSubtitles = fresh + addonSubtitles
        buildSubtitles()
    }

    /// A SubSource file: from the phone when it was fetched before, else downloaded once (unzipped, the episode's
    /// file taken out of a season pack) and kept.
    func subSourceData(_ url: URL) async -> Data? {
        guard let p = SubSource.parse(url) else { return nil }
        let lang = addonSubtitles.first { $0.url == url }?.languageCode ?? "und"
        let cache = SubtitleProviderStore.cache
        let folder = subtitleFolder
        if let saved = cache.savedFile("\(p.id)", provider: SubSource.providerID, lang: lang, in: folder),
           let d = try? Data(contentsOf: saved) {
            return d
        }
        guard let client = SubtitleProviderStore.shared.subsource, SubtitleProviderStore.shared.takeDownload() else { return nil }
        do {
            let file = try await client.fetchText(url)
            let ext = (file.name as NSString).pathExtension.lowercased()
            cache.saveFile(file.data, id: "\(p.id)", provider: SubSource.providerID, lang: lang, ext: ext, in: folder)
            return file.data
        } catch {
            NSLog("[QB subs] SubSource download %d: %@", p.id, "\(error)")
            return nil
        }
    }

    /// QBB2-16: the sync compares only files it may read without a new SubSource download (SubSource counts every
    /// download; the sync used to fetch up to 8 files and loop over every file of a language).
    func syncable(_ url: URL) -> Bool {
        guard url.scheme == SubSource.scheme else { return true }
        if cueCache[url] != nil { return true }
        guard let p = SubSource.parse(url) else { return false }
        let lang = addonSubtitles.first { $0.url == url }?.languageCode ?? "und"
        return SubtitleProviderStore.cache.savedFile("\(p.id)", provider: SubSource.providerID, lang: lang, in: subtitleFolder) != nil
    }

    /// The file's fingerprint (size + first and last 64 KB), asked once per link, then the subtitle add-ons are asked
    /// again with it so subtitles made for exactly this file come first (item 31).
    func fileHash() {
        guard let url = engineOrigin, hashedFor != url, !subtitleAddons.isEmpty else { return }
        hashedFor = url
        let headers = candidates.first { $0.url == url }?.headers ?? [:]
        let name = candidates.first { $0.url == url }?.fileName ?? url.lastPathComponent
        let fetchURL = resolvedURLs[url] ?? url
        Task { [weak self] in
            guard let hash = await Self.hash(url: fetchURL, headers: headers), let self, !self.closed else { return }
            var extra = ["videoHash": hash.hash, "videoSize": "\(hash.size)"]
            if name.count > 4 { extra["filename"] = name }
            self.loadSubtitles(addons: self.subtitleAddons, type: self.subtitleType, ids: self.subtitleIDs, extra: extra)
        }
    }

    static func hash(url: URL, headers: [String: String]) async -> (hash: String, size: Int64)? {
        func get(_ range: String) async -> (Data, Int64?)? {
            var r = HTTP.get(url, timeout: 8)
            r.setValue(range, forHTTPHeaderField: "Range")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            // Audit 6: only a 206 partial answer counts; anything else is no hash (expected for many hosts).
            guard let answer = try? await HTTP.data(r, accept: 206...206), let resp = answer.response else { return nil }
            return (answer.data, MiniHTTP.totalSize(contentRange: resp.value(forHTTPHeaderField: "Content-Range")))
        }
        guard let head = await get("bytes=0-65535"), let size = head.1, size > 131_072,
              let tail = await get("bytes=\(size - 65_536)-\(size - 1)") else { return nil }
        guard let h = FileHash.openSubtitles(size: size, head: head.0, tail: tail.0) else { return nil }
        return (h, size)
    }

    func buildSubtitles() {
        var list: [SubtitleTrack] = [SubtitleTrack(id: "off", name: L("بدون ترجمة"), from: nil, source: .off)]
        if let e = engine {
            let tracks = e.embeddedSubtitles
            let labels = TrackName.labels(tracks.map(\.name), clean: TrackName.subtitle, fallback: { L("ترجمة %@", "\($0)") })
            for (t, label) in zip(tracks, labels) {
                list.append(SubtitleTrack(id: "e\(t.id)", name: label, from: nil, source: .embedded(t.id), lang: TrackName.language(in: t.name)))
            }
        }
        let names = TrackName.labels(addonSubtitles.map(\.lang), clean: { TrackName.languageCode($0).flatMap(Self.languageName) },
                                     fallback: { L("ترجمة %@", "\($0)") })
        for (s, name) in zip(addonSubtitles, names) {
            list.append(SubtitleTrack(id: s.url.absoluteString, name: name, from: s.addonName, source: .addon(s.url), lang: s.languageCode))
        }
        if list != subtitles { subtitles = list }
        autoPick()
        warmQuick()
    }

    static func languageName(_ code: String) -> String? {
        switch code {
        case "ar": return L("العربية")
        case "en": return L("الإنجليزية")
        case "tr": return L("التركية")
        case "fr": return L("الفرنسية")
        case "es": return L("الإسبانية")
        default: return TrackName.languageName(code)
        }
    }

    /// Turns on the subtitle in the language chosen for this title (or his default from Settings), once per film;
    /// a series keeps its choice across episodes (item 25).
    func autoPick() {
        guard !autoPicked, !userPickedSubtitle, currentSubtitle == "off", subtitles.count > 1 else { return }
        guard let lang = PlaybackPrefs.shared.titles.subtitleLanguage(titleKind, titleID, defaultLanguage: SubtitlePrefs.shared.settings.language,
                                                                      original: request.item.originalLanguage) else { return }
        guard let t = subtitles.dropFirst().first(where: { $0.lang == lang }) else { return }
        if case .embedded = t.source, engine == nil { return }
        autoPicked = true
        apply(t)
    }

    /// He picked a subtitle: kept for this title (every episode of a series) and synced by itself.
    func selectSubtitle(_ t: SubtitleTrack) {
        // QBB2-22: a file picked from the list is synced as before (only the quick "عربي رسمي" pauses it).
        if speechSyncPaused { speechSyncPaused = false }
        autoPicked = true
        userPickedSubtitle = true
        subtitleFailed = nil
        apply(t, revertTo: currentSubtitle)
        PlaybackPrefs.shared.update(titleKind, titleID) { $0.subtitleLanguage = t.source == .off ? "off" : (t.lang ?? $0.subtitleLanguage) }
    }

    /// `revertTo`: his pick from the list; when its file can't be fetched or read, the subtitle he had comes back
    /// and the row says so (QBB2-16; before, the row stayed marked with no subtitle and no word).
    func apply(_ t: SubtitleTrack, revertTo previous: String? = nil) {
        switch t.source {
        case .off:
            engine?.selectEmbeddedSubtitle(nil)
            clearTimeline()
        case .embedded(let id):
            clearTimeline()
            engine?.selectEmbeddedSubtitle(id)
            engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        case .addon(let url):
            engine?.selectEmbeddedSubtitle(nil)
            loadTimeline(url, trackID: t.id, revertTo: previous)
        }
        currentSubtitle = t.id
        subtitleTiming.autoOffset = 0
        if case .addon = t.source { scheduleSync(after: 0.8) }
    }

    func clearTimeline() {
        timelineTask?.cancel()
        timeline = nil
        subtitleClock?.invalidate()
        subtitleClock = nil
        if subtitleLine != nil { subtitleLine = nil }
        if subtitleReport != nil { subtitleReport = nil }
    }

    func cues(_ url: URL) async -> [SubtitleCue]? {
        if let c = cueCache[url] { return c }
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else if url.scheme == SubSource.scheme {
            data = await subSourceData(url)
        } else {
            // Audit 6: through `HTTP` (status checked); a failure is logged with the file name.
            do {
                data = try await HTTP.data(HTTP.get(url, timeout: 15, headers: ["Accept": "*/*"])).data
            } catch {
                QBLog.failure("subs", "download \(url.lastPathComponent)", error)
                data = nil
            }
        }
        guard let data else { return nil }
        // QBB2-22: broken lines are mended or skipped, never dropped quietly; the report is kept for the list's note.
        let report = await Task.detached(priority: .userInitiated) { SubtitleParser.read(data) }.value
        if report.skipped > 0 || report.repaired > 0 {
            NSLog("[QB subs] %@: %ld skipped, %ld repaired, %ld noted (%@)", url.lastPathComponent,
                  report.skipped, report.repaired, report.kept, report.encoding.rawValue)
        }
        let parsed = report.cues
        guard !parsed.isEmpty else { return nil }
        cueCache[url] = parsed
        reportCache[url] = report
        return parsed
    }

    func loadTimeline(_ url: URL, trackID: String? = nil, revertTo previous: String? = nil) {
        clearTimeline()
        subtitleLoading = cueCache[url] == nil ? trackID : nil
        timelineTask = Task { [weak self] in
            guard let self else { return }
            let c = await self.cues(url)
            guard !Task.isCancelled, !self.closed else { return }
            if self.subtitleLoading == trackID { self.subtitleLoading = nil }
            guard let c else {
                if let trackID, self.currentSubtitle == trackID { self.subtitleCouldNotLoad(trackID, revertTo: previous) }
                return
            }
            self.timeline = SubtitleTimeline(c)
            self.subtitleReport = self.reportCache[url]
            self.startSubtitleClock()
        }
    }

    /// QBB2-16: the picked file did not come: its row says "ما قدرت أحمّل الملف" for a few seconds and the
    /// subtitle he had before comes back (off when there was none).
    func subtitleCouldNotLoad(_ id: String, revertTo previous: String?) {
        subtitleFailed = id
        let back = subtitles.first { $0.id == previous && $0.id != id } ?? subtitles.first
        if let back { apply(back) }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.subtitleFailed == id { self?.subtitleFailed = nil }
        }
    }

    /// Audit fix 1: playing ↔ paused. The subtitle clock (20 Hz) stops while paused and starts again on play; the
    /// main ticker slows to once a second while paused. Nothing else changes (the same line, the same second).
    func playStateChanged() {
        if isPlaying {
            if timeline != nil, subtitleClock == nil { startSubtitleClock() }
        } else {
            subtitleClock?.invalidate()
            subtitleClock = nil
            subtitleTick()
        }
        if ticker != nil { startTicker() }
    }

    func startSubtitleClock() {
        subtitleClock?.invalidate()
        subtitleClock = nil
        // Audit fix 1: paused, the line is read once now; play starts the clock (playStateChanged).
        guard isPlaying else {
            subtitleTick()
            return
        }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.subtitleTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        subtitleClock = t
        subtitleTick()
    }

    /// The line for the picture on screen now (the engine's displayed time, never the sound's clock: item 26).
    func subtitleTick() {
        guard let timeline else { return }
        let now = engine?.displayTime ?? time
        let line = timeline.text(at: now, offset: subtitleTiming.total)
        if line != subtitleLine { subtitleLine = line }
    }

    /// QBB2-22: half a second per press (was a quarter); the number in the row answers at once.
    func subtitlesEarlier() {
        subtitleTiming.nudge(-SubtitleSettings.quickStep)
        timingChanged()
    }

    func subtitlesLater() {
        subtitleTiming.nudge(SubtitleSettings.quickStep)
        timingChanged()
    }

    // MARK: QBB2-22: the quick subtitle switch (عربي رسمي / عربي مُزامن تلقائيًا / English)

    func quickInfo(_ t: SubtitleTrack) -> SubtitleQuick.Track {
        var embedded = false
        var canSync = false
        switch t.source {
        case .embedded: embedded = true
        case .addon(let u): canSync = syncable(u)
        case .off: break
        }
        return SubtitleQuick.Track(lang: t.lang, embedded: embedded, syncable: canSync, matched: matchedSubtitles.contains(t.id))
    }

    /// The file a quick choice plays now (nil: none in that language yet).
    func quickTrack(_ c: SubtitleQuick.Choice) -> SubtitleTrack? {
        let list = Array(subtitles.dropFirst())
        guard let i = SubtitleQuick.pick(c, in: list.map { quickInfo($0) }) else { return nil }
        return list[i]
    }

    /// The quick choice the subtitle on screen stands for.
    var currentQuick: SubtitleQuick.Choice? {
        let t = subtitles.first { $0.id == currentSubtitle && $0.source != .off }
        return SubtitleQuick.current(track: t.map { quickInfo($0) }, syncOn: PlaybackPrefs.shared.autoSync && !speechSyncPaused)
    }

    /// One tap: the file changes at once (its lines were fetched ahead, warmQuick) and the sync follows the choice.
    func selectQuick(_ c: SubtitleQuick.Choice) {
        guard let t = quickTrack(c) else { return }
        let pause = c == .arabicOfficial
        if c == .arabicSynced, !PlaybackPrefs.shared.autoSync {
            PlaybackPrefs.shared.autoSync = true
            syncState = .idle
        }
        if t.id != currentSubtitle {
            speechSyncPaused = false
            selectSubtitle(t)
        }
        if speechSyncPaused != pause { speechSyncPaused = pause }
        if pause {
            syncTask?.cancel()
            subtitleTiming.autoOffset = 0
            if syncState != .off { syncState = .idle }
        } else {
            scheduleSync(after: 0.5)
        }
        engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        subtitleTick()
    }

    /// The three quick choices' files are fetched once the film plays, so a switch shows its line at once.
    func warmQuick() {
        guard phase == .playing, !closed else { return }
        for c in SubtitleQuick.Choice.allCases {
            guard let t = quickTrack(c), case .addon(let u) = t.source, cueCache[u] == nil, !warmedQuick.contains(u) else { continue }
            warmedQuick.insert(u)
            Task { [weak self] in _ = await self?.cues(u) }
        }
    }

    func togglePiP() {
        _ = (engine as? NativeEngine)?.togglePiP()
    }

    func timingChanged() {
        engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        let manual = subtitleTiming.offset
        PlaybackPrefs.shared.update(titleKind, titleID) { $0.manualOffset = manual }
        subtitleTick()
    }

    /// The switch shared with Settings (item 42).
    func setAutoSync(_ on: Bool) {
        PlaybackPrefs.shared.autoSync = on
        if on, speechSyncPaused { speechSyncPaused = false }
        if on { syncState = .idle; scheduleSync(after: 0.3) } else {
            syncTask?.cancel()
            syncState = .off
            subtitleTiming.autoOffset = 0
            subtitleTick()
        }
    }

    /// Syncs again by hand (the same automatic sync, now).
    /// QBB2-16: answers at once in the sync line: listening (the button turns into its ring), or why it can't now.
    func resync() {
        syncRetry = 0
        if speechSyncPaused { speechSyncPaused = false }
        guard case .addon = subtitles.first(where: { $0.id == currentSubtitle })?.source else {
            syncState = .notAddonSubtitle
            return
        }
        guard phase == .playing, isPlaying else {
            syncState = .needsPlaying
            return
        }
        guard PlaybackPrefs.shared.autoSync, !Services.uiTest else { return }
        syncState = .listening
        scheduleSync(after: 0)
    }

    // MARK: automatic sync to the speech (items 5, 26, 31, 42)

    /// Runs by itself: when a subtitle loads, after a seek, after a stall or a source change, and every 10 minutes
    /// (a file can drift). Nothing to press.
    func scheduleSync(after delay: Double) {
        guard PlaybackPrefs.shared.autoSync, !speechSyncPaused, !Services.uiTest else { return }
        guard case .addon = subtitles.first(where: { $0.id == currentSubtitle })?.source else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.runSync()
        }
    }

    func runSync() async {
        guard !speechSyncPaused, phase == .playing, isPlaying, let e = engine, let origin = engineOrigin,
              case .addon(let chosenURL) = subtitles.first(where: { $0.id == currentSubtitle })?.source else { return }
        guard await SpeechListener.authorized() else { syncState = .unsure; return }
        syncState = .listening
        let listenURL: URL = (cache != nil && engineOrigin != nil) ? (playbackURLForListening ?? origin) : (resolvedURLs[origin] ?? origin)
        let headers = cache == nil ? (candidates.first { $0.url == origin }?.headers ?? [:]) : [:]
        let speechLang = audioTracks.first { $0.id == currentAudio }?.lang ?? audioTarget ?? request.item.originalLanguage
        let at = e.time + 0.5
        // QBB2-14: the subtitle files this sync compares are fetched while the film is being listened to (they were
        // fetched one after another only after listening). Each is fetched once and kept as before.
        let chosenLangNow = subtitles.first { $0.id == currentSubtitle }?.lang
        var warmURLs = [chosenURL] + addonSubtitles.filter { $0.languageCode == speechLang && syncable($0.url) }.prefix(4).map(\.url)
        if !userPickedSubtitle {
            warmURLs += addonSubtitles.filter { $0.languageCode == chosenLangNow && $0.url != chosenURL && syncable($0.url) }.prefix(4).map(\.url)
        }
        let missing = Set(warmURLs).filter { cueCache[$0] == nil }
        let warm = Task { [weak self] in
            guard let me = self else { return }
            await withTaskGroup(of: Void.self) { group in
                for u in missing { group.addTask { @MainActor in _ = await me.cues(u) } }
            }
        }
        let heard = await SpeechListener.listen(url: listenURL, headers: headers, start: at, language: speechLang)
        guard !Task.isCancelled, !closed else { warm.cancel(); return }
        guard heard.count >= 3 else {
            // A quiet scene: listen again a little later (at the first talk), at most three times.
            syncRetry += 1
            syncState = .idle
            if syncRetry <= 3 { scheduleSync(after: 15) } else { syncState = .unsure }
            return
        }
        await withTaskCancellationHandler { await warm.value } onCancel: { warm.cancel() }
        guard !Task.isCancelled, !closed else { return }
        syncRetry = 0
        let chosenLang = subtitles.first { $0.id == currentSubtitle }?.lang
        // A file in the language spoken: the words give its offset directly.
        var reference: (cues: [SubtitleCue], offset: Double)?
        let refCandidates = addonSubtitles.filter { $0.languageCode == speechLang && syncable($0.url) }.prefix(4)
        // QBB2-14: the matching math runs off the main thread (same functions, same order, same answers); it used
        // to run on the main thread while the film played.
        for s in refCandidates {
            guard let c = await cues(s.url),
                  let off = await Task.detached(priority: .userInitiated, operation: { SubtitleSync.offset(heard: heard, cues: c) }).value
            else { continue }
            reference = (c, off)
            matchedSubtitles.insert(s.url.absoluteString)
            break
        }
        let starts = SubtitleSync.speechStarts(heard)
        let ref = reference
        func fit(_ c: [SubtitleCue]) async -> (offset: Double, score: Double)? {
            await Task.detached(priority: .userInitiated) { () -> (offset: Double, score: Double)? in
                if let ref { return SubtitleSync.fit(other: c, reference: ref.cues, referenceOffset: ref.offset) }
                return SubtitleSync.fit(speechStarts: starts, cues: c)
            }.value
        }
        var bestURL = chosenURL
        var best: (offset: Double, score: Double)?
        if let c = await cues(chosenURL) {
            if chosenLang == speechLang,
               let w = await Task.detached(priority: .userInitiated, operation: { SubtitleSync.offset(heard: heard, cues: c) }).value {
                best = (w, 1)
            } else {
                best = await fit(c)
            }
        }
        // The file was picked automatically: the one of its language that fits this film best wins (item 31).
        if !userPickedSubtitle, (best?.score ?? 0) < 0.8 {
            for s in addonSubtitles where s.languageCode == chosenLang && s.url != chosenURL && syncable(s.url) {
                guard !Task.isCancelled else { return }
                guard let c = await cues(s.url), let f = await fit(c) else { continue }
                if f.score > (best?.score ?? 0) + 0.1 { best = f; bestURL = s.url }
                if (best?.score ?? 0) >= 0.8 { break }
            }
        }
        guard !Task.isCancelled, !closed else { return }
        guard let b = best else { syncState = .unsure; return }
        if bestURL != chosenURL, let t = subtitles.first(where: { $0.source == .addon(bestURL) }) {
            currentSubtitle = t.id
            loadTimeline(bestURL)
        }
        matchedSubtitles.insert(bestURL.absoluteString)
        subtitleTiming.autoOffset = b.offset
        syncState = .synced
        lastSyncAt = Date()
        subtitleTick()
        note(bestURL, String(format: "synced %+.2fs fit %.2f words %d", b.offset, b.score, heard.count))
        // Checked again later in the film.
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.runSync()
        }
    }
}
