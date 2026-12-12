import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    /// QBB2-29: just back with a playing film, `t` is far behind the second he left on and he did not seek since.
    func behindReturn(_ t: Double) -> Bool {
        guard let g = returnGuard else { return false }
        if Date() > g.until || closed { returnGuard = nil; behindSince = nil; return false }
        return AwayRecovery.jumpedBack(reported: t, expected: g.second, seekedSince: seekAskedAt > g.seekAt)
    }

    /// QBB2-66: `t` is far behind the anchored second (see `anchor`) and he did not seek since.
    func belowAnchor(_ t: Double) -> Bool {
        guard let a = anchor else { return false }
        if Date() > a.until || closed || seekAskedAt > a.seekAt { anchor = nil; return false }
        return AwayRecovery.jumpedBack(reported: t, expected: a.second, seekedSince: false)
    }

    /// QBB2-66: the film must be on `second` now (back from away, a reopen).
    func setAnchor(_ second: Double) {
        guard second > 1 else { return }
        anchor = (second, Date().addingTimeInterval(40), seekAskedAt)
    }

    // MARK: QBB2-20: opening the film again at its second (back from the background, a dead link)

    /// The second to go on from: the film's, else the saved one when the engine lost it.
    var resumeSecond: Double {
        guard let e = engine else { return time > 1 ? time : PlaybackServices.resume.resume(key) ?? time }
        return reopenPoint(e)
    }

    /// QBB2-20: the second a reopen goes back to, taken before anything is stopped: the film's own while the engine
    /// is healthy, else the last good one, else the saved one (never the 0 a failing engine can report).
    func reopenPoint(_ e: PlayerEngine) -> Double {
        // QBB2-66: never a reading below the anchored second.
        if belowAnchor(time), let a = anchor { return a.second }
        return AwayRecovery.reopenSecond(current: time, lastGood: lastGoodSecond, saved: PlaybackServices.resume.resume(key),
                                  engineHealthy: !e.state.isFailed && e.state != .ended)
    }

    /// QBB2-20: once the reopened film shows a picture and knows its length, it must be at `at` (VLC can ignore the
    /// start time or a seek given before the link could seek, and the film came back at 0:00). Behind by more than
    /// 5 s: seek there again (twice at most). His own seek meanwhile ends the check.
    func verifyPosition(_ e: PlayerEngine, at: Double) {
        verifyTask?.cancel()
        verifyTask = Task { [weak self] in
            var verify = ResumeVerify(target: at)
            let end = Date().addingTimeInterval(15)
            while Date() < end {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, !self.closed, self.engine === e else { return }
                let ready = e.hasPicture && (e.duration ?? 0) > 1
                switch verify.check(reported: e.reportedTime, ready: ready) {
                case .wait: continue
                case .ok:
                    // QBB2-66: it is on its second: readings are his again.
                    if let a = self.anchor, abs(a.second - at) < 1 { self.anchor = nil }
                    return
                case .giveUp:
                    self.note(self.currentURL ?? URL(fileURLWithPath: "/"), String(format: "reopen: still at %.0fs, wanted %.0fs", e.reportedTime, at))
                    return
                case .seek:
                    self.note(self.currentURL ?? URL(fileURLWithPath: "/"), String(format: "reopen: at %.0fs, back to %.0fs", e.reportedTime, at))
                    e.seek(to: at)
                    self.time = at
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    /// A real end (the end card, the next episode): the last 90 s, the last 2 % or the credits.
    func isRealEnd(_ t: Double) -> Bool {
        AwayRecovery.isRealEnd(time: t, duration: duration, creditsStart: segments?.creditsStart(duration: duration))
    }

    /// After play: the film must move within a few seconds; if it does not and nothing is read, the link is dead.
    func watchAfterResume(_ e: PlayerEngine, at: Double) {
        let before = e.time
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AwayRecovery.resumeWatch * 1_000_000_000))
            guard let self, let e2 = self.engine, e2 === e, self.isPlaying, self.phase == .playing,
                  !self.reopening, !self.closed,
                  AwayRecovery.watchdogsRun(playing: self.isPlaying, appActive: UIApplication.shared.applicationState == .active),
                  !e2.seekPending else { return }
            let moved = abs(e2.time - before) >= 0.3
            let reading = (self.readMeter.bytesPerSecond ?? 0) >= 20_000
            if !moved && !reading { self.reopenHere(at: at, play: true, reason: "stuck after resume") }
        }
    }

    /// The film opened again at `at`, his sound/subtitle choices kept: first the same link (when the inside server
    /// still serves it), then the same source resolved afresh (a signed or debrid link may have expired, the cache
    /// gets a new local link), then the other sources (as a total failure does). The loading line shows meanwhile.
    func reopenHere(at: Double, play: Bool, reason: String) {
        guard !reopening, !recovering, !closed, phase == .playing, let e = engine else { return }
        // QBB2-29: a reopen checks its own second (ResumeVerify); the return's guard steps aside.
        returnGuard = nil
        behindSince = nil
        if abs(at - reopenSecond) > 10 { reopenCount = 0 }
        reopenSecond = at
        reopenCount += 1
        setAnchor(at)
        let url = currentURL ?? URL(fileURLWithPath: "/")
        if reopenCount > AwayRecovery.maxReopens {
            note(url, "reopen: still stops at \(Int(at))s")
            if duration > 0, at >= duration * 0.9 {
                reopenGaveUp = true
                finishFilm()
            } else {
                isPlaying = play
                recover()
            }
            return
        }
        reopening = true
        ended = false
        isPlaying = play
        buffering = false
        stall.reset()
        stalledSince = nil
        note(url, String(format: "reopen (%@) at %.1fs", reason, at))
        let row = current
        let generation = pickGeneration
        let localLink = cacheURL
        let source = engineOrigin.flatMap { u in candidates.first { $0.url == u } }
        // The loading line (the switching screen) over the film while it opens again, never a black still screen.
        switchTarget = row
        resumeAfterSwitch = play
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .switching }
        Task { [weak self] in
            guard let self else { return }
            defer { self.reopening = false; self.backFromAway = false }
            // No connection: wait for it first (up to 2 min).
            var waited = 0
            while !NetPath.shared.online, waited < 120, !self.closed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 1. The same link, when it still leads somewhere (the inside server still on its port).
            var sameWorks = true
            if let link = localLink { sameWorks = await StreamCache.shared.serves(link) }
            if sameWorks, self.engine === e {
                e.reload(at: at)
                // The reload shows a frame and keeps a paused film paused; one that should play is told so (before
                // the reload's restore reads it).
                if play { e.play() }
                if await self.opened(e, play: play, within: 8) {
                    self.reopenDone(e, play: play, at: at)
                    self.note(url, "reopen: same link ok")
                    return
                }
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 2. The same source resolved again (fresh link, fresh cache stream), at the same second.
            if let s = source, self.lock.beginSwitch(self.token, .totalFailure) {
                self.resolvedURLs[s.url] = nil
                self.failures[s.url] = nil
                let o = await self.openBounded(s, at: at, timeout: 20)
                self.lock.endSwitch(self.token)
                if let o, !self.closed, generation == self.pickGeneration {
                    o.engine.setMuted(false)
                    if play { o.engine.play() } else { o.engine.pause() }
                    self.install(o.engine, url: s.url)
                    self.reopenDone(o.engine, play: play, at: at)
                    self.note(url, "reopen: source resolved again ok")
                    return
                }
                if let o { self.discard(o.engine) }
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 3. The other sources at this second (the stopped card only if none plays).
            self.note(url, "reopen: same source failed, trying others")
            self.switchTarget = nil
            self.phase = .playing
            self.isPlaying = play
            self.time = at
            self.recover()
        }
    }

    /// The engine shows the film again (moving when it should play, a frame when paused) within `seconds`.
    func opened(_ e: PlayerEngine, play: Bool, within seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        let base = e.time
        while Date() < end {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if closed || engine !== e { return false }
            if e.state.isFailed || e.state == .ended { return false }
            if e.hasPicture {
                // QBB2-20: paused, a frame is enough (VLC says "loading" until the film has moved once).
                if !play && (e.state == .paused || e.state == .playing || e.state == .loading) { return true }
                if play && e.state == .playing && abs(e.time - base) >= 0.3 { return true }
            }
        }
        return false
    }

    func reopenDone(_ e: PlayerEngine, play: Bool, at: Double) {
        setAnchor(at)
        verifyPosition(e, at: at)
        if at > 1 { lastGoodSecond = at }
        switchTarget = nil
        filmFrame = nil
        isPlaying = play
        if play { markPending() }
        stall.reset()
        stalledSince = nil
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
        scheduleSync(after: 4)
    }

    func interrupted(began: Bool, shouldResume: Bool) {
        guard phase == .playing, let e = engine else { return }
        if began {
            if isPlaying { wasPlayingBeforeBackground = true; e.pause(); isPlaying = false }
        } else if shouldResume, wasPlayingBeforeBackground {
            wasPlayingBeforeBackground = false
            isPlaying = true
            e.play()
        }
    }

    func outputLost() {
        guard isPlaying, let e = engine else { return }
        e.pause()
        isPlaying = false
    }
}
