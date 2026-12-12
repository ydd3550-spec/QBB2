import SwiftUI
import UIKit
import QBKit

/// Audit 9: part of `PlayerController`, moved here unchanged from PlayerController.swift (pure move).
extension PlayerController {
    // MARK: sources panel and his pick

    /// He picked a source. On the preparing screen: the list closes by itself and this screen loads it (14d/14e).
    /// Mid-film: the preparing screen comes back over the paused film with its own picture, the new link opens at
    /// the same second, and if it fails the film goes on from the old link at that second (14b).
    func pick(_ row: SourceRow) {
        let s = row.stream
        guard !closed else { return }
        // QBB2-19: another row picked while one is still loading: the loading one is let go now and this one starts
        // (before, every pick after the first did nothing until the first one timed out). The same row again: no-op.
        let superseding = switchingURL != nil
        if superseding {
            if switchingURL == s.url { return }
            pickTask?.cancel()
            note(s.url, "picked while another pick loaded: that one let go")
        }
        if !superseding, (phase == .playing || phase == .stopped), s.url == currentURL, phase == .playing { return }
        switchingURL = s.url
        failures[s.url] = nil
        attemptLive = nil
        pickGeneration += 1
        let generation = pickGeneration
        let midFilm = superseding ? pickMidFilm : (phase == .playing || phase == .stopped)
        pickMidFilm = midFilm
        let at = midFilm ? (superseding ? pickAt : time) : (PlaybackServices.resume.resume(key) ?? 0)
        pickAt = at
        if !midFilm {
            userTookOver = true
            waitingForPick = false
            phase = .checking
            sourceNumber = (rows.firstIndex { $0.id == row.id } ?? 0) + 1
            switchTarget = row
        } else if superseding {
            switchTarget = row
        } else {
            switchTarget = row
            let wasPlaying = isPlaying
            engine?.pause()
            Task { [weak self] in
                guard let self else { return }
                if let f = await self.engine?.captureFrame() { self.filmFrame = f }
            }
            withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.35)) { phase = .switching }
            progress = 0.1
            resumeAfterSwitch = wasPlaying
        }
        pickTask = Task {
            var got = lock.beginSwitch(token, .userChoice)
            var waited = 0
            while !got && waited < 60 && !closed && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
                got = lock.beginSwitch(token, .userChoice)
            }
            // A newer pick took over while this one waited: it does nothing more.
            guard generation == pickGeneration else {
                if got { lock.endSwitch(token) }
                return
            }
            guard got else {
                switchingURL = nil
                if midFilm { backToOldSource() }
                return
            }
            withAnimation(Motion.smoothOut(0.6)) { progress = 0.35 }
            let o = await openBounded(s, at: at, timeout: Self.pickTimeout)
            lock.endSwitch(token)
            // QBB2-19: a newer pick let this one go: its engine (if one opened) goes, nothing else changes.
            guard generation == pickGeneration else {
                if let o { discard(o.engine) }
                return
            }
            attemptLive = nil
            withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
            if let o, !closed {
                if !candidates.contains(s) { candidates.append(s) }
                install(o.engine, url: s.url)
                installed = true
                switchTarget = nil
                filmFrame = nil
                if midFilm {
                    o.engine.setMuted(false)
                    if resumeAfterSwitch { o.engine.play() } else { o.engine.pause() }
                    isPlaying = resumeAfterSwitch
                    withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
                    fileHash()
                    scheduleSync(after: 2)
                } else {
                    reveal()
                }
            } else {
                if let o { discard(o.engine) }
                if failures[s.url] == nil { failures[s.url] = .broken }
                if midFilm {
                    backToOldSource()
                } else if !closed, manualRound, !installed {
                    // QBB2-32: «أختار بنفسي»: back to his list (that row now dimmed with its reason).
                    switchTarget = nil
                    userTookOver = false
                    phase = .searching
                    waitingForPick = true
                } else if !closed {
                    switchTarget = nil
                    phase = .failed
                }
            }
            switchingURL = nil
        }
    }
    static let pickTimeout: TimeInterval = 25

    /// QBB2-19: his pick opened with a hard end (TryBudget.hardLimit): whatever the open waits on, it is cancelled
    /// past that, and the failure screen (or the old source mid-film) comes back instead of loading for ever.
    func openBounded(_ s: AddonStream, at start: Double, timeout: TimeInterval) async
        -> (engine: PlayerEngine, missing: Bool)? {
        let hard = TryBudget.hardLimit(timeout)
        return await withTaskGroup(of: (Bool, (engine: PlayerEngine, missing: Bool)?).self,
                                   returning: ((engine: PlayerEngine, missing: Bool)?).self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self else { return (true, nil) }
                return (true, await self.open(s, at: start, timeout: timeout, byUser: true))
            }
            group.addTask { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(hard * 1_000_000_000))
                return (false, nil)
            }
            var result: (engine: PlayerEngine, missing: Bool)?
            var opened = false
            for await (isOpen, o) in group {
                if isOpen {
                    opened = true
                    result = o
                } else if !opened, !Task.isCancelled {
                    note(s.url, String(format: "hard limit %.0fs: let go", hard))
                    if !closed, failures[s.url] == nil { failures[s.url] = .slow }
                }
                group.cancelAll()
            }
            return result
        }
    }

    /// The new link failed mid-film: the old one goes on at the same second.
    func backToOldSource() {
        switchTarget = nil
        filmFrame = nil
        guard let e = engine else { phase = .stopped; return }
        e.seek(to: time)
        if resumeAfterSwitch { e.play() }
        isPlaying = resumeAfterSwitch
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
    }

    /// The network pill: the same link opened again cleanly at the same second, his sound and subtitle choices
    /// kept. Never another source.
    func refresh() {
        guard let e = engine, phase == .playing else { return }
        Haptics.press()
        e.reload(at: reopenPoint(e))
        markPending(refresh: true)
        stall.reset()
        stalledSince = nil
        scheduleSync(after: 6)
        note(currentURL ?? URL(fileURLWithPath: "/"), "refreshed by him")
    }

    /// Total failure after the start: the same link once more at the same second, then the next links under the
    /// frozen picture; the stopped card only when nothing plays.
    func recover() {
        guard !recovering, lock.beginSwitch(token, .totalFailure) else { return }
        recovering = true
        // QBB2-66: the film's real second (never a 0 the failing player reports).
        let at = engine.map { reopenPoint($0) } ?? time
        Task {
            defer { recovering = false }
            // No connection: wait for it instead of blaming the links (item 35).
            var waited = 0
            while !NetPath.shared.online, waited < 120, !closed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            if let e = engine, let url = engineOrigin, let s = candidates.first(where: { $0.url == url }) {
                e.reload(at: at)
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if engine === e, !e.state.isFailed, e.hasPicture {
                    lock.endSwitch(token)
                    return
                }
                _ = s
            }
            var swapped = false
            for s in candidates where s.url != engineOrigin && !closed {
                if case .some(.dead) = probes[s.url] { continue }
                if failures[s.url] != nil { continue }
                if let o = await open(s, at: at, timeout: 15) {
                    o.engine.setMuted(false)
                    if isPlaying { o.engine.play() } else { o.engine.pause() }
                    install(o.engine, url: s.url)
                    swapped = true
                    break
                }
            }
            lock.endSwitch(token)
            if !swapped && !closed {
                savePosition(flush: true)
                isPlaying = false
                withAnimation(Motion.fade) { phase = .stopped }
            }
        }
    }
}
