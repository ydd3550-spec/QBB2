import AVFoundation
import Foundation
import Speech

/// QBB2-23: voice search from the mic in the search field. Arabic (ar-SA) or English by the app language, on the
/// phone itself when the language supports it. The words appear in the field as they are heard; it stops by itself
/// 1.6 s after the last word (or after 15 s), or with a second tap. Microphone and audio-session work runs on its
/// own queue, never on the main thread; the film's audio setting (movie playback) is put back afterwards.
@MainActor
final class VoiceSearch: ObservableObject {
    @Published private(set) var listening = false
    /// Microphone or speech permission refused (the mic shows crossed out; Settings turns it back on).
    @Published private(set) var denied = false
    /// Speech recognition is not available for this language on this phone.
    @Published private(set) var unavailable = false

    /// Words heard so far (partial results), and whether they are final.
    var onText: ((String, Bool) -> Void)?

    private let rig = VoiceRig()
    private var generation = 0
    private var silence: Task<Void, Never>?
    private var cap: Task<Void, Never>?

    func toggle(arabic: Bool) {
        if listening { stop() } else { Task { await start(arabic: arabic) } }
    }

    func start(arabic: Bool) async {
        guard !listening else { return }
        guard await Self.permissions() else { denied = true; return }
        denied = false
        let locale = Locale(identifier: arabic ? "ar-SA" : "en-US")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { unavailable = true; return }
        unavailable = false
        generation += 1
        let gen = generation
        listening = true
        let ok = await rig.start(recognizer: recognizer) { [weak self] text, final, failed in
            Task { @MainActor in self?.heard(text, final: final, failed: failed, gen: gen) }
        }
        guard ok, gen == generation else {
            if gen == generation { listening = false }
            return
        }
        cap?.cancel()
        cap = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
        armSilence(gen, first: true)
    }

    func stop() {
        guard listening else { return }
        listening = false
        generation += 1
        silence?.cancel()
        cap?.cancel()
        let rig = rig
        Task.detached(priority: .userInitiated) { await rig.stop() }
    }

    private func heard(_ text: String, final: Bool, failed: Bool, gen: Int) {
        guard gen == generation, listening else { return }
        if !text.isEmpty { onText?(text, final) }
        if final || failed { stop(); return }
        armSilence(gen, first: false)
    }

    /// Stops after a pause: 1.6 s after the last words (5 s before the first one).
    private func armSilence(_ gen: Int, first: Bool) {
        silence?.cancel()
        let wait: UInt64 = first ? 5_000_000_000 : 1_600_000_000
        silence = Task { [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            self.stop()
        }
    }

    private static func permissions() async -> Bool {
        let speech: Bool
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = true
        case .notDetermined:
            speech = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        default: speech = false
        }
        guard speech else { return false }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
    }
}

/// The microphone, the recognition request and the audio session, all used on one serial queue.
private final class VoiceRig: @unchecked Sendable {
    private let queue = DispatchQueue(label: "qb.voice-search", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    typealias Handler = @Sendable (String, Bool, Bool) -> Void

    func start(recognizer: SFSpeechRecognizer, handler: @escaping Handler) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            queue.async { c.resume(returning: self.startHere(recognizer: recognizer, handler: handler)) }
        }
    }

    func stop() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                self.stopHere()
                c.resume()
            }
        }
    }

    private func startHere(recognizer: SFSpeechRecognizer, handler: @escaping Handler) -> Bool {
        stopHere()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            NSLog("[QB voice] session failed: %@", "\(error)")
            restoreSession()
            return false
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .search
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { restoreSession(); return false }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch {
            NSLog("[QB voice] engine failed: %@", "\(error)")
            input.removeTap(onBus: 0)
            restoreSession()
            return false
        }
        self.engine = engine
        self.request = request
        self.task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            handler(text, result?.isFinal ?? false, error != nil)
        }
        return true
    }

    private func stopHere() {
        guard engine != nil || request != nil || task != nil else { return }
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.finish()
        engine = nil
        request = nil
        task = nil
        restoreSession()
    }

    /// Back to the app's own audio setting (the player's movie playback session), the microphone released.
    private func restoreSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
    }
}
