import SwiftUI
import UIKit
import QBKit

/// What an engine is doing.
enum EngineState: Equatable {
    case idle, loading, playing, paused, ended
    case failed(String)

    var isFailed: Bool { if case .failed = self { return true }; return false }
}

/// One track in the file (sound or subtitles).
struct EngineTrack: Equatable, Identifiable {
    let id: Int32
    let name: String
}

/// The two engines behind one face: VLC (opens everything) and AVPlayer (Apple's own, for MP4 and HLS). The
/// controller only talks to this.
@MainActor
protocol PlayerEngine: AnyObject {
    var name: String { get }
    /// The view the picture is drawn in.
    var view: UIView { get }
    var state: EngineState { get }
    /// The film's second for the bar (held at the target while a seek runs).
    var time: Double { get }
    /// The second of the picture on screen now, for the subtitles: moves smoothly between the player's readings and
    /// stops at the last shown frame when the picture falls behind (item 26).
    var displayTime: Double { get }
    var duration: Double? { get }
    /// The first frame was really drawn (the film is visible).
    var hasPicture: Bool { get }
    /// Bytes read from the network so far (nil = unknown).
    var readBytes: Int64? { get }
    /// Seconds of film loaded ahead, when the engine knows it exactly (AVPlayer).
    var loadedAhead: Double? { get }
    var videoHeight: Int? { get }
    var audioTracks: [EngineTrack] { get }
    var currentAudio: Int32 { get }
    var embeddedSubtitles: [EngineTrack] { get }
    var currentEmbeddedSubtitle: Int32 { get }
    /// Called on the main thread when the state changes or the tracks change.
    var onChange: (() -> Void)? { get set }

    func load(url: URL, headers: [String: String], start: Double, muted: Bool, maxHeight: Int?)
    func play()
    func pause()
    func seek(to seconds: Double)
    func setMuted(_ on: Bool)
    func selectAudio(_ id: Int32)
    func selectEmbeddedSubtitle(_ id: Int32?)
    func setEmbeddedSubtitleDelay(_ seconds: Double)
    func setMaxHeight(_ height: Int?)
    /// The same link opened again at this second (the network pill, a frozen picture, back from the lock screen).
    func reload(at seconds: Double)
    /// The app came back to the front: rebuild what does not survive the background.
    func cameBack()
    /// Stops and frees everything; safe to call twice. Never blocks the main thread.
    func shutdown()
    /// The picture on screen now (for the switching screen), nil when the engine cannot give it.
    func captureFrame() async -> UIImage?
    /// QBB2-13: fill the screen (edges cut, no black bars) or fit inside it. While filling, the black-bar crop is
    /// ignored by the engine.
    func setFill(_ on: Bool)
    /// QBB2-16: a seek was asked for and the player has not reached it yet.
    var seekPending: Bool { get }
    /// QBB2-20: the player's own second (not the target shown while a seek is pending): a reopen checks it.
    var reportedTime: Double { get }
}

extension PlayerEngine {
    /// QBB2-16: a seek was asked for and the player has not reached it yet (the ±10 buttons show their ring).
    var seekPending: Bool { false }
    var reportedTime: Double { time }
}

/// Holds the engine's view; the playing engine's view is on top, a replacement waits under it during a switch.
struct EngineSurface: UIViewRepresentable {
    let container: UIView
    func makeUIView(context: Context) -> UIView { container }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Box to hand UIKit / VLC objects to the command queue (all touched from that one queue in order).
final class Unchecked<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
