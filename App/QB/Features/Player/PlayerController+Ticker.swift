import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: isPlaying ? Self.tickerInterval.playing : Self.tickerInterval.paused,
                      repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func engineChanged() {
        readTracks()
        syncFormat()
    }

    /// QBB2-30: the badges follow the engine's reading (published only when they change).
    func syncFormat() {
        let b = engine?.nowPlaying ?? .none
        if b != nowPlaying { nowPlaying = b }
    }

    func tick() {
        guard let e = engine, phase == .playing || phase == .switching else { return }
        if let d = e.duration, d > 0, abs(d - duration) > 1 { duration = d }
        if abs(e.time - time) >= 0.25 { time = e.time }
        // Audit fix 1: no 20 Hz subtitle clock while paused; the line still follows a seek made while paused.
        if !isPlaying { subtitleTick() }
        let behind = behindReturn(e.time)
        if (e.state == .playing || e.state == .paused), e.hasPicture, !e.seekPending, !reopening, !behind,
           !belowAnchor(e.time) { lastGoodSecond = e.time }
        // Network pill.
        let now = ProcessInfo.processInfo.systemUptime
        readMeter.feed(readBytes: e.readBytes, at: now)
        if let c = cache {
            meter.feed(readBytes: c.fetchedBytes, at: now)
            if duration > 0, c.size > 0 {
                let rate = Double(c.size) / duration
                if c.filmRate == nil || abs((c.filmRate ?? 0) - rate) > 1000 { c.filmRate = rate }
                meter.filmBytesPerSecond = rate
            }
            meter.ahead(seconds: c.aheadStored)
        } else {
            meter.feed(readBytes: e.readBytes, at: now)
            meter.ahead(seconds: e.loadedAhead)
        }
        countDataUsed(c: cache, e: e)
        // QBB2-14: published only when the pill's text changes (the raw reading differs almost every tick, which
        // rebuilt the whole screen 4 times a second even with the controls hidden).
        if NetworkMeter.speedText(netSpeed) != NetworkMeter.speedText(meter.bytesPerSecond) { netSpeed = meter.bytesPerSecond }
        if netAhead.map({ Int($0) }) != meter.aheadSeconds.map({ Int($0) }) { netAhead = meter.aheadSeconds }
        if stallSoon != meter.stallSoon { stallSoon = meter.stallSoon }
        guard phase == .playing else { return }
        // QBB2-20: no watchdog while paused or away from the app (a paused film came back at 0:00 after ~5 s away).
        let watch = AwayRecovery.watchdogsRun(playing: isPlaying, appActive: UIApplication.shared.applicationState == .active)
        // QBB2-29: back with a playing film and the player went back to the start on its own (a dead link opened
        // again from 0:00): opened again at the second he left on.
        if behind, watch, let g = returnGuard, !e.seekPending {
            if behindSince == nil { behindSince = Date() }
            if let b = behindSince, Date().timeIntervalSince(b) >= 1.5 {
                returnGuard = nil
                behindSince = nil
                reopenHere(at: g.second, play: true, reason: String(format: "back at %.0fs, wanted %.0fs", e.time, g.second))
                return
            }
        } else {
            behindSince = nil
        }
        let buf = stall.feed(wantPlaying: isPlaying && e.state != .ended, time: e.time)
        if buf != buffering { buffering = buf }
        updateFeedback(e)
        // A long stall with nothing arriving: the same link again at the same second (the network pill does this
        // by hand); the next opens wait longer before the first frame.
        if buf && watch {
            if stalledSince == nil { stalledSince = Date() }
            // QBB2-16: never while the player still reads (from what the phone stored too): only when nothing comes.
            if let s = stalledSince,
               StallReload.should(stalledFor: Date().timeIntervalSince(s), fetchRate: meter.bytesPerSecond,
                                  readRate: readMeter.bytesPerSecond, aheadStored: cache?.aheadStored ?? e.loadedAhead,
                                  online: NetPath.shared.online) {
                stalledSince = Date()
                (e as? VLCEngine)?.slowReloadNext()
                e.reload(at: reopenPoint(e))
                note(currentURL ?? URL(fileURLWithPath: "/"), "stalled, reloaded")
                scheduleSync(after: 6)
            } else if let s = stalledSince,
                      AwayRecovery.readerDead(stalledFor: Date().timeIntervalSince(s), aheadStored: cache?.aheadStored,
                                              readRate: readMeter.bytesPerSecond) {
                // QBB2-20: film stored ahead ("301 ث") but the player reads none of it: its local link is dead.
                stalledSince = Date()
                reopenHere(at: reopenPoint(e), play: true, reason: "stored film not read")
            }
        } else {
            stalledSince = nil
        }
        if isPlaying, Date().timeIntervalSince(lastSave) >= 5 { savePosition(flush: false) }
        switch e.state {
        case .ended:
            // QBB2-20: the end card only at a real end; "ended" with time left is a dropped link: opened again here.
            // QBB2-20: paused or away, an early "ended" waits for his play (togglePlay opens it again there).
            if !ended, Date().timeIntervalSince(replayAt) > 3.5 {
                if isRealEnd(time) { finishFilm() } else if watch { reopenHere(at: reopenPoint(e), play: true, reason: "ended early") }
            }
        case .failed:
            if let d = Optional(duration), FilmEnd.reached(time: time, duration: d) {
                if !ended { finishFilm() }
            } else if watch {
                // QBB2-20: the same second opened again first (a fresh link if the old one expired), then the others.
                // Paused or away: nothing now; his play opens it again (togglePlay).
                reopenHere(at: reopenPoint(e), play: true, reason: "failed")
            }
        default:
            break
        }
    }

    /// QBB2-61: see `dataUsed`.
    func countDataUsed(c: CachedStream?, e: PlayerEngine) {
        if dataUsedSource != currentURL {
            dataUsedSource = currentURL
            dataUsedBase = 0
            dataUsedLast = 0
        }
        guard let raw = c?.fetchedBytes ?? e.readBytes else { return }
        if raw < dataUsedLast { dataUsedBase += dataUsedLast }   // a new connection counts from 0 again
        dataUsedLast = raw
        dataUsed = dataUsedBase + dataUsedLast
    }

    /// QBB2-16: clears the in-button feedback once what it waited for happened (the film moved, the seek landed,
    /// the sound track is the one asked for), or after a while so a ring never stays for good.
    func updateFeedback(_ e: PlayerEngine) {
        if let since = pendingSince {
            let moved = abs(e.time - pendingBase) > 0.3 && e.state == .playing
            if moved || !isPlaying || Date().timeIntervalSince(since) > 10 {
                pendingSince = nil
                if startPending { startPending = false }
                if refreshing { refreshing = false }
            }
        }
        let seekShown = e.seekPending && Date().timeIntervalSince(seekAskedAt) > 0.6 ? seekDirection : 0
        if seekShown != seekBusy { seekBusy = seekShown }
        if let a = audioSwitching, e.currentAudio == a || Date().timeIntervalSince(audioSwitchAt) > 2 {
            // A moment after the track is set, so the caption is seen and the sound has come back.
            if Date().timeIntervalSince(audioSwitchAt) > 0.8 { audioSwitching = nil }
        }
    }

    /// QBB2-16 (temporary): the resume's sound counters on screen for 6 s.
    func showAudioDiagnostic(_ line: String) {
        audioDiagnostic = line
        note(currentURL ?? URL(fileURLWithPath: "/"), line)
        audioDiagnosticClear?.cancel()
        audioDiagnosticClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.audioDiagnostic = nil
        }
    }

    /// The film was asked to start moving (resume, watch again, reload): the play button rings until it does.
    func markPending(refresh: Bool = false) {
        pendingSince = Date()
        pendingBase = engine?.time ?? time
        if refresh { refreshing = true } else { startPending = true }
    }

    func finishFilm() {
        // QBB2-20: never the end card with time left (a stop, an error, a dropped stream): the film opens again.
        guard isRealEnd(time) || reopenGaveUp else {
            if let e = engine { reopenHere(at: reopenPoint(e), play: isPlaying, reason: "end with time left") }
            return
        }
        realEnd = isRealEnd(time) && !reopenGaveUp
        reopenGaveUp = false
        ended = true
        isPlaying = false
        if duration > 0 { time = duration }
        savePosition(flush: true)
    }
}
