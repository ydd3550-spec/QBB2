import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    /// Opens one link under the current picture, muted. Returns the engine once it shows real frames, with
    /// `missing` true when every sound track is labeled in another language than the one wanted.
    func open(_ stream: AddonStream, at start: Double, timeout: TimeInterval, byUser: Bool = false,
                      skippable: Bool = false, racing: Bool = false) async -> (engine: PlayerEngine, missing: Bool)? {
        // A new try starts with no "مصدر ثاني" pending (one pressed for the link before never stops this one).
        // (QBB2-16: a link raced beside it leaves that to the main try.)
        if !racing {
            skipRequested = false
            skipping = false
        }
        // Wait (briefly) for an older VLC copy closing the same link, so it is never opened twice at once.
        // QBB2-14: only that link waits (was: any VLC copy closing any link held every open up to 3 s).
        var waited = 0
        // (fixes34: a VLC copy may have been reading the link's resolved host, the debrid file link, instead.)
        func closingSame() -> Bool { VLCEngine.isStopping(stream.url) || resolvedURLs[stream.url].map(VLCEngine.isStopping) == true }
        while closingSame(), waited < 30, !closed, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000); waited += 1 }
        // QBB2-14: the link the file is really read from (a debrid link followed once; a redirect the check saw).
        let tryEnd = Date().addingTimeInterval(timeout)
        guard let origin = await resolveOrigin(stream, timeout: timeout) else {
            // "مصدر ثاني" while a torrent was being readied: let go, not blamed.
            if skippable && skipRequested { note(stream.url, "skipped"); return nil }
            if !closed, !Task.isCancelled, NetPath.shared.online, failures[stream.url] == nil { failures[stream.url] = .broken }
            return nil
        }
        // QBB2-30: a link whose name says nothing (no extension) waits a moment (1.2 s at most) for its quick check,
        // whose type (MP4 / QuickTime / HLS) can send it to AVPlayer.
        if EngineChoice.pick(url: stream.url) == .vlc, stream.url.pathExtension.isEmpty, probeInfo[stream.url] == nil,
           case .some(.pending) = probes[stream.url], !nativeFailed.contains(stream.url) {
            var w = 0
            while probeInfo[stream.url] == nil, w < 12, !closed, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000); w += 1 }
        }
        let openTimeout = max(3, tryEnd.timeIntervalSinceNow)
        // The engine is picked by the add-on's own link (its file name), as before; QBB2-30: a link whose name says
        // nothing goes to AVPlayer when the quick check's type is MP4 / QuickTime / HLS.
        let probed = probedType(stream.url)
        let choice = EngineChoice.pick(url: stream.url, contentType: probed, nativeFailed: nativeFailed.contains(stream.url))
        let typeOnly = choice == .native && EngineChoice.byTypeOnly(url: stream.url, contentType: probed)
        if typeOnly { note(stream.url, "AVPlayer by type \(EngineChoice.kind(probed))") }
        let e: PlayerEngine
        if choice == .native { e = NativeEngine() } else {
            let vlc = VLCEngine()
            vlc.startAudioLanguages = startAudioLanguages
            e = vlc
        }
        // AVPlayer keeps following the add-on's link itself (as before); the cache (VLC) reads the file's host.
        var playURL = choice == .native && !LinkCheck.isTorrent(stream.url) ? stream.url : origin
        var cached: CachedStream?
        let scheme = origin.scheme?.lowercased() ?? ""
        if choice == .vlc, scheme == "http" || scheme == "https", !stream.url.path.lowercased().contains(".m3u8"),
           !origin.path.lowercased().contains(".m3u8"),
           let c = StreamCache.shared.open(origin: origin, headers: stream.headers, contentType: probeInfo[stream.url]?.type,
                                           aheadSeconds: ReadAhead.seconds(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData),
                                           profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData) {
            playURL = c.url
            cached = c.stream
        }
        let v = e.view
        v.frame = container.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(v, at: 0)
        e.load(url: playURL, headers: cached == nil ? stream.headers : [:], start: start, muted: true,
               maxHeight: PlaybackPrefs.shared.data.maxHeight)
        let began = Date()
        let deadline = began.addingTimeInterval(openTimeout)
        var end = "timeout"
        var liveAt = Date.distantPast
        var liveBytes: Int64 = 0
        var liveSpeed: Double?
        while Date() < deadline {
            if closed || Task.isCancelled || (userTookOver && !byUser) { end = "cancelled"; break }
            if skippable && skipRequested { end = "skipped"; break }
            let got = cached?.fetchedBytes ?? e.readBytes
            // QBB2-16: almost nothing came in 6 s: the host is too slow for this film, let it go now (was: the
            // whole 20 s). Bytes coming but no picture yet: it keeps its full time.
            if (skippable || racing), !byUser, !e.hasPicture, Date().timeIntervalSince(began) > 6, let got, got < 256 * 1024 {
                end = "slow-start"
                break
            }
            // QBB2-16: the status line's time and speed, refreshed about once a second (main try only).
            if !racing, Date().timeIntervalSince(liveAt) >= 1 {
                if let got, liveAt != .distantPast {
                    let v = Double(max(0, got - liveBytes)) / Date().timeIntervalSince(liveAt)
                    liveSpeed = liveSpeed.map { $0 * 0.5 + v * 0.5 } ?? v
                }
                liveBytes = got ?? 0
                liveAt = Date()
                let secs = Int(Date().timeIntervalSince(began))
                var text = L("%@ث", "\(secs)")
                if let v = liveSpeed { text += " · " + PreparingView.isolate(String(format: "%.1f MB/s", v / 1_048_576)) }
                if attemptLive != text { attemptLive = text }
            }
            if case .some(.dead) = probes[stream.url] { end = "dead-check"; break }
            // QBB2-30: AVPlayer was chosen by the host's type only and shows nothing after 10 s: VLC takes over now
            // (AVPlayer waits instead of failing on a host it cannot read well).
            if typeOnly, !e.hasPicture, Date().timeIntervalSince(began) > 10, !nativeFailed.contains(stream.url) {
                nativeFailed.insert(stream.url)
                discard(e)
                note(stream.url, "native by type: no picture in 10 s, VLC")
                return await open(stream, at: start, timeout: max(8, deadline.timeIntervalSinceNow), byUser: byUser,
                                  skippable: skippable)
            }
            if case .failed(let why) = e.state {
                end = why
                // The cache could not read this host in pieces: the same link, straight from the host.
                if let c = cached, c.failed {
                    cached = nil
                    StreamCache.shared.close(c)
                    discard(e)
                    note(stream.url, "cache refused, direct")
                    return await openDirect(stream, origin: origin, at: start, timeout: max(5, deadline.timeIntervalSinceNow), byUser: byUser)
                }
                // AVPlayer could not play the file: the same link in VLC.
                if choice == .native, !nativeFailed.contains(stream.url) {
                    nativeFailed.insert(stream.url)
                    discard(e)
                    note(stream.url, "native failed: \(why), VLC")
                    return await open(stream, at: start, timeout: max(8, deadline.timeIntervalSinceNow), byUser: byUser,
                                      skippable: skippable)
                }
                break
            }
            if e.hasPicture, e.state == .playing || e.state == .paused {
                note(stream.url, String(format: "played %.1fs %@", Date().timeIntervalSince(began), e.name))
                let names = e.audioTracks.map(\.name)
                let ids = e.audioTracks.map(\.id)
                var missing = false
                switch AudioTrackPicker.pick(names: names, ids: ids, original: request.item.originalLanguage, preferred: audioPreference) {
                case .pick(let id): if e.currentAudio != id { e.selectAudio(id) }
                case .missing: missing = true
                case .keep: break
                }
                quality = stream.quality
                // QBB2-13: the stream belongs to this engine only (was one shared slot that a later open could
                // hand to another engine, or leave open when this engine was thrown away).
                if let c = cached { engineCaches[ObjectIdentifier(e)] = (c, playURL) }
                return (engine: e, missing: missing)
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        note(stream.url, String(format: "%@ %.1fs", end, Date().timeIntervalSince(began)))
        if end != "cancelled" && end != "skipped" {
            // No connection: the link is not blamed (it is tried again when the network is back).
            if !NetPath.shared.online { tried.remove(stream.url) }
            else { failures[stream.url] = end == "timeout" || end == "slow-start" ? .slow : (end == "dead-check" ? (failures[stream.url] ?? .refused) : .broken) }
        }
        discard(e)
        if let c = cached { StreamCache.shared.close(c) }
        return nil
    }

    /// QBB2-14: "مصدر ثاني" while preparing: the link being tried now is let go (not marked as failed) and the next
    /// one starts at once. Does nothing mid-film or when he picked a link himself.
    func skipCurrentAttempt() {
        guard attempt != nil, !userTookOver, phase == .checking else { return }
        skipRequested = true
        skipping = true
        attemptNote = L("يتخطى…")
        Haptics.tick()
    }

    /// QBB2-14: one session for following a debrid link (the service may take a few seconds to answer).
    static let resolveSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 15
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// QBB2-14: the link to read the file from. A debrid resolve link is followed once (one small request), and the
    /// file host it leads to is used from then on; Torrentio's "not ready" stand-in video is a failed try, not a film.
    /// Other links: the redirect the quick check saw, else the link itself. nil = this link can't be played now.
    func resolveOrigin(_ stream: AddonStream, timeout: TimeInterval) async -> URL? {
        if let r = resolvedURLs[stream.url] { return r }
        if LinkCheck.isMagnet(stream.url) { return await resolveTorrent(stream, timeout: timeout) }
        guard LinkCheck.isDebridResolve(stream.url) else { return stream.url }
        attemptNote = L("يجهّز التورنت عبر %@…", LinkCheck.debridService(of: stream.url) ?? "Debrid")
        defer { attemptNote = nil }
        let h = await LinkCheck.readHead(url: stream.url, headers: stream.headers, session: Self.resolveSession,
                                         timeout: min(12, max(3, timeout)))
        guard !closed, !Task.isCancelled else { return nil }
        guard let status = h.status else {
            note(stream.url, "debrid: no answer")
            failures[stream.url] = .slow
            return nil
        }
        let final = h.finalURL ?? stream.url
        if LinkCheck.isDebridPlaceholder(final) {
            note(stream.url, "debrid: not ready (\(final.lastPathComponent))")
            failures[stream.url] = .notVideo
            return nil
        }
        if LinkCheck.verdict(h, url: final) == .dead {
            note(stream.url, "debrid: \(status)")
            failures[stream.url] = .refused
            return nil
        }
        if final != stream.url { resolvedURLs[stream.url] = final }
        probeInfo[stream.url] = (h.size, h.contentType)
        return final
    }

    /// QBB2-14: a torrent result (the app's own magnet) is handed to his debrid service only now, when it is tried:
    /// the service gets it, the file is picked, and a plain link comes back within this try's time. A torrent the
    /// service does not have ready (not cached) is let go and the next link starts. "مصدر ثاني" stops the wait.
    func resolveTorrent(_ stream: AddonStream, timeout: TimeInterval) async -> URL? {
        guard let active = DebridStore.shared.active else {
            note(stream.url, "torrent: no debrid service")
            failures[stream.url] = .refused
            return nil
        }
        let service = active.service
        attemptNote = L("يجهّز التورنت عبر %@…", service.name)
        defer { attemptNote = nil }
        // A little time is kept for the player to open the link the service gives.
        let deadline = Date().addingTimeInterval(max(3, timeout - 4))
        let outcome = await DebridStore.shared.resolver.resolve(
            service, key: active.key, magnet: stream.url, fileIndex: stream.fileIndex, fileName: stream.fileName,
            season: request.season, episode: request.episode, deadline: deadline,
            stop: { [weak self] in
                guard let me = self else { return true }
                return await me.torrentWaitOver()
            })
        guard !closed, !Task.isCancelled else { return nil }
        switch outcome {
        case .ready(let url):
            note(stream.url, "torrent via \(service.name): ready")
            resolvedURLs[stream.url] = url
            return url
        case .notReady:
            if skipRequested { return nil }
            note(stream.url, "torrent via \(service.name): not ready")
            failures[stream.url] = .slow
            return nil
        case .failed(let why):
            note(stream.url, "torrent: \(why)")
            failures[stream.url] = .refused
            return nil
        }
    }

    /// The torrent wait ends: the player closed, he pressed "مصدر ثاني", or the try was let go (QBB2-19).
    func torrentWaitOver() -> Bool { closed || skipRequested || Task.isCancelled }

    func openDirect(_ stream: AddonStream, origin: URL, at start: Double, timeout: TimeInterval, byUser: Bool) async -> (engine: PlayerEngine, missing: Bool)? {
        let e = VLCEngine()
        e.startAudioLanguages = startAudioLanguages
        let v = e.view
        v.frame = container.bounds
        container.insertSubview(v, at: 0)
        e.load(url: origin, headers: stream.headers, start: start, muted: true, maxHeight: PlaybackPrefs.shared.data.maxHeight)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if closed || Task.isCancelled || (userTookOver && !byUser) { break }
            if e.state.isFailed { break }
            if e.hasPicture, e.state == .playing || e.state == .paused {
                quality = stream.quality
                return (engine: e, missing: false)
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        if NetPath.shared.online { failures[stream.url] = .broken }
        discard(e)
        return nil
    }

    func note(_ url: URL, _ text: String) {
        let line = "\(url.lastPathComponent): \(text)"
        tryLog.append(line)
        if tryLog.count > 40 { tryLog.removeFirst(tryLog.count - 40) }
        NSLog("[QB player] %@", line)
    }

    func discard(_ e: PlayerEngine) {
        e.onChange = nil
        e.shutdown()
        // An engine thrown away before it was installed (a fallback, a losing candidate): its stream stops too.
        if let c = engineCaches.removeValue(forKey: ObjectIdentifier(e)), c.stream !== cache {
            StreamCache.shared.close(c.stream)
        }
    }

    /// Puts an engine on top; the old one (if any) goes away after it.
    func install(_ e: PlayerEngine, url: URL?) {
        let old = engine
        let oldCache = cache
        container.bringSubviewToFront(e.view)
        engine = e
        engineOrigin = url
        let mine = engineCaches.removeValue(forKey: ObjectIdentifier(e))
        cache = mine?.stream
        cacheURL = mine?.url
        currentURL = url ?? currentURL
        if let u = url { failures[u] = nil }
        rememberSource(url)
        meter.reset()
        readMeter.reset()
        e.onChange = { [weak self] in self?.engineChanged() }
        (e as? NativeEngine)?.onPiPChange = { [weak self] on in self?.pipActive = on }
        (e as? NativeEngine)?.preparePiP()
        if pipActive, !(e is NativeEngine) { pipActive = false }
        (e as? VLCEngine)?.onAudioDiagnostic = { [weak self] line in self?.showAudioDiagnostic(line) }
        if currentSubtitle.hasPrefix("e") { currentSubtitle = "off" }
        readTracks()
        syncFormat()
        if let old { discard(old) }
        if let oc = oldCache, oc !== cache { StreamCache.shared.close(oc) }
        e.setEmbeddedSubtitleDelay(subtitleTiming.total)
        // QBB2-13: fill the screen wins over the black-bar crop while it is on.
        if PlaybackPrefs.shared.fillScreen { e.setFill(true) } else if PlaybackPrefs.shared.cropBars { applyCrop() }
    }

    func reveal() {
        lock.reveal(token)
        guard let e = engine else { return }
        e.setMuted(false)
        e.play()
        isPlaying = true
        stall.reset()
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
        UIApplication.shared.isIdleTimerDisabled = true
        startTicker()
        fileHash()
        warmQuick()
        scheduleSync(after: 1.5)
    }

    // MARK: while playing

    /// Audit fix 1: 4 times a second while the film plays, once a second while it is paused (the network pill,
    /// the away checks and a seek that lands while paused still follow, at a fraction of the wake-ups).
    static let tickerInterval = (playing: 0.25, paused: 1.0)
}
