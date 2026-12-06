import AVFoundation
import Foundation
import Speech
import QBKit

@_silgen_name("qb_speech_capture")
private func qb_speech_capture(_ url: UnsafePointer<CChar>, _ options: UnsafePointer<CChar>, _ isFile: Int32, _ rate: Int32,
                               _ out: UnsafeMutablePointer<Float>, _ capacity: Int32, _ starts: UnsafeMutablePointer<Double>,
                               _ state: UnsafeMutablePointer<Int64>,
                               _ startSec: Double, _ seconds: Double, _ timeout: Double) -> Int32
@_silgen_name("qb_speech_capture_cancel")
private func qb_speech_capture_cancel(_ state: UnsafeMutablePointer<Int64>)
@_silgen_name("qb_speech_capture_estimates_count")
private func qb_speech_capture_estimates_count(_ state: UnsafePointer<Int64>) -> Int32

/// Listens to a few seconds of the film and writes down the words with their film seconds, on the phone itself
/// (Apple's speech recognition, on-device only: nothing is sent anywhere). The sound is read by a second, silent copy
/// of VLC from the same link (through the app's cache, so nothing is downloaded twice); four short pieces are read
/// at once so about 12 seconds of film are heard in about 3 seconds.
enum SpeechListener {
    /// Film language → recognizer language.
    static func locale(for lang: String?) -> Locale? {
        switch (lang ?? "en").lowercased() {
        case "en": return Locale(identifier: "en-US")
        case "ar": return Locale(identifier: "ar-SA")
        case "fr": return Locale(identifier: "fr-FR")
        case "es": return Locale(identifier: "es-ES")
        case "de": return Locale(identifier: "de-DE")
        case "it": return Locale(identifier: "it-IT")
        case "tr": return Locale(identifier: "tr-TR")
        case "ja": return Locale(identifier: "ja-JP")
        case "ko": return Locale(identifier: "ko-KR")
        case "hi": return Locale(identifier: "hi-IN")
        case "pt": return Locale(identifier: "pt-BR")
        case "ru": return Locale(identifier: "ru-RU")
        case "zh": return Locale(identifier: "zh-CN")
        default: return nil
        }
    }

    /// Asks once for permission (iOS shows its own question the first time). False when refused.
    static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        default:
            return await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        }
    }

    /// Words heard from `start` for `pieces` × `piece` seconds of film. Empty when nothing could be heard.
    static func listen(url: URL, headers: [String: String], start: Double, language: String?,
                       pieces: Int = 4, piece: Double = 3.5) async -> [HeardWord] {
        guard let loc = locale(for: language), let rec = SFSpeechRecognizer(locale: loc), rec.isAvailable,
              rec.supportsOnDeviceRecognition else { return [] }
        return await withTaskGroup(of: [HeardWord].self) { group in
            for i in 0..<pieces {
                let at = start + Double(i) * (piece - 0.5)
                group.addTask {
                    guard let audio = await capture(url: url, headers: headers, start: at, seconds: piece),
                          !Task.isCancelled else { return [] }
                    return await recognize(audio.samples, rate: 16_000, startsAt: audio.start, recognizer: rec)
                }
            }
            var all: [HeardWord] = []
            for await w in group { all += w }
            // Overlapping pieces hear the same word twice: keep one per word and second.
            var seen = Set<String>()
            return all.sorted { $0.time < $1.time }.filter { seen.insert("\($0.text.lowercased())@\(Int($0.time * 4))").inserted }
        }
    }

    private struct Captured { let samples: [Float]; let start: Double }

    /// QBB2-12: the listening copies of VLC run on their own threads, never on Swift's shared task threads. The
    /// crash log showed six of those threads stuck inside old listens (each waits up to 20 s for VLC), which leaves
    /// the rest of the app's background work with nowhere to run. A listen that is no longer wanted (a seek, a new
    /// subtitle, the player closed) now tells VLC to stop at once instead of running to its end.
    private static let captureQueue = DispatchQueue(label: "qb.speech.capture", qos: .utility, attributes: .concurrent)

    /// The C side's shared state (progress, stop flag, estimates), freed only when both the listen and its stop
    /// request are done with it.
    private final class CaptureState: @unchecked Sendable {
        let ptr: UnsafeMutablePointer<Int64>
        init() {
            ptr = UnsafeMutablePointer<Int64>.allocate(capacity: 3)
            ptr.initialize(repeating: 0, count: 3)
        }
        deinit { ptr.deallocate() }
    }

    private static func capture(url: URL, headers: [String: String], start: Double, seconds: Double) async -> Captured? {
        if Task.isCancelled { return nil }
        let state = CaptureState()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Captured?, Never>) in
                captureQueue.async {
                    c.resume(returning: runCapture(url: url, headers: headers, start: start, seconds: seconds, state: state))
                }
            }
        } onCancel: {
            qb_speech_capture_cancel(state.ptr)
        }
    }

    private static func runCapture(url: URL, headers: [String: String], start: Double, seconds: Double,
                                   state: CaptureState) -> Captured? {
        let rate = 16_000
        let capacity = Int(seconds * Double(rate)) + rate
        let out = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        let starts = UnsafeMutablePointer<Double>.allocate(capacity: 4096)
        defer { out.deallocate(); starts.deallocate() }
        var opts: [String] = []
        for (k, v) in headers {
            switch k.lowercased() {
            case "user-agent": opts.append(":http-user-agent=\(v)")
            case "referer", "referrer": opts.append(":http-referrer=\(v)")
            default: break
            }
        }
        let target = url.isFileURL ? url.path : url.absoluteString
        let n = target.withCString { u in
            opts.joined(separator: "\n").withCString { o in
                qb_speech_capture(u, o, url.isFileURL ? 1 : 0, Int32(rate), out, Int32(capacity), starts, state.ptr, start, seconds, 20)
            }
        }
        let got = SpeechSamples.readable(reported: Int(n), capacity: capacity)
        guard SpeechSamples.isUsable(count: got, rate: rate) else { return nil }
        let count = min(Int(qb_speech_capture_estimates_count(state.ptr)), 4096)
        let est = Array(UnsafeBufferPointer(start: starts, count: max(0, count))).filter { $0.isFinite && abs($0 - start) < 5 }
        let begin = est.isEmpty ? start : est.sorted()[est.count / 2]
        return Captured(samples: Array(UnsafeBufferPointer(start: out, count: got)), start: begin)
    }

    private static func recognize(_ samples: [Float], rate: Double, startsAt: Double, recognizer: SFSpeechRecognizer) async -> [HeardWord] {
        // QBB2-15: an empty (or too short) capture is skipped, never copied through a nil base address.
        guard SpeechSamples.isUsable(count: samples.count, rate: Int(rate)),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let ch = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                if let base = src.baseAddress { ch.update(from: base, count: src.count) }
            }
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = false
        request.append(buffer)
        request.endAudio()
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<[HeardWord], Never>) in
            once.set(c)
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    once.finish(result.bestTranscription.segments.map { HeardWord(text: $0.substring, time: startsAt + $0.timestamp) })
                } else if error != nil {
                    once.finish([])
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
                task.cancel()
                once.finish([])
            }
        }
    }
}

/// Resumes a continuation once, from whichever thread answers first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var c: CheckedContinuation<[HeardWord], Never>?

    func set(_ c: CheckedContinuation<[HeardWord], Never>) {
        lock.lock(); self.c = c; lock.unlock()
    }

    func finish(_ v: [HeardWord]) {
        lock.lock()
        let k = c
        c = nil
        lock.unlock()
        k?.resume(returning: v)
    }
}
