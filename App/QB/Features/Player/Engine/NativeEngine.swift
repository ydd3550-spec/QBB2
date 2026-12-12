import AVFoundation
import AVKit
import UIKit
import QBKit

/// A view whose layer is the AVPlayer picture.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    /// Audit 8: no `as!`. `layerClass` makes the layer an AVPlayerLayer; the fallback is never reached.
    private lazy var fallbackLayer = AVPlayerLayer()
    var playerLayer: AVPlayerLayer { (layer as? AVPlayerLayer) ?? fallbackLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Apple's own player for MP4 / MOV and HLS links (hardware, smooth, exact loaded time, quality cap for the data
/// saver). Old QB opened these natively first too ("smoothest"); a link it cannot play goes to VLC.
@MainActor
final class NativeEngine: NSObject, PlayerEngine {
    let name = "AVPlayer"
    private let layerView = PlayerLayerView()
    var view: UIView { layerView }
    private let player = AVPlayer()
    private var item: AVPlayerItem?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var notes: [NSObjectProtocol] = []
    private var ticker: Timer?
    var onChange: (() -> Void)?

    private(set) var state: EngineState = .idle {
        didSet { if state != oldValue { onChange?() } }
    }
    private(set) var time: Double = 0
    private(set) var duration: Double?
    private(set) var audioTracks: [EngineTrack] = []
    private(set) var currentAudio: Int32 = -1
    private(set) var embeddedSubtitles: [EngineTrack] = []
    private(set) var currentEmbeddedSubtitle: Int32 = -1
    private(set) var videoHeight: Int?
    private(set) var loadedAhead: Double?
    /// QBB2-30: HDR / Dolby Vision / Atmos as the playing tracks really are (empty until they are read).
    private(set) var nowPlaying: NowPlayingBadges = .none
    fileprivate var formatFacts: (video: VideoFormatFacts?, audio: AudioFormatFacts?)?
    fileprivate var formatTask: Task<Void, Never>?
    fileprivate var hdrNote: NSObjectProtocol?

    private var url: URL?
    private var headers: [String: String] = [:]
    private var maxHeight: Int?
    private var started = false
    private var shut = false
    private var wantsPlay = true
    private var hasPlayed = false
    private var seekHold = SeekHold()
    private var loadStarted = Date()
    /// QBB2-22: Picture in Picture (made on demand) and who hears when it starts / stops.
    fileprivate var pip: AVPictureInPictureController?
    fileprivate var pipObservation: NSKeyValueObservation?
    var onPiPChange: ((Bool) -> Void)?
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func load(url: URL, headers: [String: String], start: Double, muted: Bool, maxHeight: Int?) {
        guard !started else { return }
        started = true
        self.url = url
        self.headers = headers
        self.maxHeight = maxHeight
        player.isMuted = muted
        layerView.playerLayer.player = player
        AudioSession.shared.activate()
        open(start: start)
        startTicker()
        // QBB2-30: the screen's HDR can come and go (Low Power Mode, an AirPlay screen): the badge follows it.
        hdrNote = NotificationCenter.default.addObserver(forName: AVPlayer.eligibleForHDRPlaybackDidChangeNotification,
                                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyFormat() }
        }
    }

    private func open(start: Double) {
        guard let url else { return }
        clearItem()
        var options: [String: Any] = [:]
        if !headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        // Read well ahead (item 28): up to 5 minutes, less on the saver / Low Data Mode.
        item.preferredForwardBufferDuration = ReadAhead.seconds(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData)
        if let h = maxHeight { item.preferredMaximumResolution = CGSize(width: Double(h) * 16 / 9, height: Double(h)) }
        self.item = item
        player.replaceCurrentItem(with: item)
        player.automaticallyWaitsToMinimizeStalling = true
        state = .loading
        hasPlayed = false
        loadStarted = Date()
        if start > 1 {
            seekHold.begin(start, now: Self.uptime)
            time = start
            item.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)) { _ in }
        }
        observations.append(item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let failed = it.status == .failed
            let reason = it.error?.localizedDescription ?? "failed"
            Task { @MainActor in if failed { self?.state = .failed(reason) } }
        })
        notes.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state = .ended }
        })
        notes.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state = .failed("stopped") }
        })
        if wantsPlay { player.play() }
    }

    private func clearItem() {
        observations.forEach { $0.invalidate() }
        observations = []
        notes.forEach { NotificationCenter.default.removeObserver($0) }
        notes = []
        player.replaceCurrentItem(with: nil)
        item = nil
    }

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func poll() {
        guard started, !shut, let item, !state.isFailed, state != .ended else { return }
        let t = player.currentTime().seconds
        if t.isFinite { time = seekHold.resolve(reported: t, now: Self.uptime) }
        if !hasPlayed, t.isFinite, player.timeControlStatus == .playing, layerView.playerLayer.isReadyForDisplay {
            hasPlayed = true
            readTracks()
            readFormat()
        }
        let d = item.duration.seconds
        if d.isFinite, d > 0 { duration = d }
        if let r = item.loadedTimeRanges.map({ $0.timeRangeValue }).first(where: { $0.containsTime(player.currentTime()) }) {
            loadedAhead = max(0, r.end.seconds - t)
        }
        let size = item.presentationSize
        if size.height > 0 { videoHeight = Int(size.height) }
        switch player.timeControlStatus {
        case .playing: state = hasPlayed ? .playing : .loading
        case .paused: if hasPlayed { state = .paused }
        case .waitingToPlayAtSpecifiedRate: if !hasPlayed { state = .loading }
        @unknown default: break
        }
        // Nothing at all in 25 s: the link does not answer (same limit as VLC).
        if !hasPlayed, wantsPlay, Date().timeIntervalSince(loadStarted) > 25 { state = .failed("timeout") }
    }

    var displayTime: Double { time }

    var hasPicture: Bool { hasPlayed && layerView.playerLayer.isReadyForDisplay }

    var readBytes: Int64? {
        guard let events = item?.accessLog()?.events, !events.isEmpty else { return nil }
        return events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
    }

    private func readTracks() {
        guard let item else { return }
        Task { @MainActor [weak self] in
            guard let asset = item.asset as AVAsset? else { return }
            let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            guard let self else { return }
            self.audioGroup = audio
            self.legibleGroup = legible
            self.audioTracks = (audio?.options ?? []).enumerated().map { EngineTrack(id: Int32($0.offset), name: Self.label($0.element)) }
            self.embeddedSubtitles = (legible?.options ?? []).enumerated()
                .filter { !$0.element.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
                .map { EngineTrack(id: Int32($0.offset), name: Self.label($0.element)) }
            if let audio, let sel = item.currentMediaSelection.selectedMediaOption(in: audio), let i = audio.options.firstIndex(of: sel) {
                self.currentAudio = Int32(i)
            }
            self.onChange?()
        }
    }

    private var audioGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?

    private static func label(_ o: AVMediaSelectionOption) -> String {
        var s = o.displayName
        if let tag = o.extendedLanguageTag ?? o.locale?.identifier, !s.contains(tag) { s += " [\(tag)]" }
        return s
    }

    func play() {
        guard started, !shut else { return }
        wantsPlay = true
        AudioSession.shared.activate()
        player.play()
    }

    func pause() {
        guard started, !shut else { return }
        wantsPlay = false
        player.pause()
        if hasPlayed { state = .paused }
    }

    func seek(to seconds: Double) {
        guard started, !shut else { return }
        let target = max(0, seconds)
        seekHold.begin(target, now: Self.uptime)
        time = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.3, preferredTimescale: 600))
    }

    func setMuted(_ on: Bool) { player.isMuted = on }

    func selectAudio(_ id: Int32) {
        guard let g = audioGroup, g.options.indices.contains(Int(id)) else { return }
        item?.select(g.options[Int(id)], in: g)
        currentAudio = id
        onChange?()
        // QBB2-30: another sound track: its format (Atmos or not) is read again.
        if hasPlayed { readFormat() }
    }

    func selectEmbeddedSubtitle(_ id: Int32?) {
        guard let g = legibleGroup else { return }
        if let id, g.options.indices.contains(Int(id)) {
            item?.select(g.options[Int(id)], in: g)
            currentEmbeddedSubtitle = id
        } else {
            item?.select(nil, in: g)
            currentEmbeddedSubtitle = -1
        }
        onChange?()
    }

    func setEmbeddedSubtitleDelay(_ seconds: Double) {}

    func setMaxHeight(_ height: Int?) {
        maxHeight = height
        if let h = height { item?.preferredMaximumResolution = CGSize(width: Double(h) * 16 / 9, height: Double(h)) }
        else { item?.preferredMaximumResolution = .zero }
    }

    func reload(at seconds: Double) {
        guard started, !shut else { return }
        let keep = currentAudio
        open(start: seconds)
        if keep >= 0 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.selectAudio(keep)
            }
        }
    }

    func cameBack() {
        guard started, !shut else { return }
        // QBB2-22: the picture lives in the system's Picture in Picture window: its layer is not touched.
        if pipActive { AudioSession.shared.activate(); return }
        AudioSession.shared.activate()
        // A layer that went to the background can keep a stale frame: re-attached.
        layerView.playerLayer.player = nil
        layerView.playerLayer.player = player
    }

    func shutdown() {
        guard !shut else { return }
        shut = true
        pipObservation = nil
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
        pip = nil
        ticker?.invalidate()
        ticker = nil
        formatTask?.cancel()
        formatTask = nil
        if let n = hdrNote { NotificationCenter.default.removeObserver(n) }
        hdrNote = nil
        player.pause()
        clearItem()
        layerView.playerLayer.player = nil
        layerView.removeFromSuperview()
        state = .idle
    }

    /// Black bars inside the picture cut away: the picture is enlarged until the real part fills the screen's height
    /// (or width), centred; the container clips the rest. nil = the full frame.
    func crop(contentShare: Double?) {
        guard !filling else { return }
        guard let k = contentShare, k > 0.3, k < 1 else {
            layerView.transform = .identity
            return
        }
        let v = layerView.playerLayer.videoRect
        let b = layerView.bounds
        guard v.width > 0, v.height > 0, b.width > 0, b.height > 0 else { return }
        let scale = min(b.height / (v.height * CGFloat(k)), b.width / v.width)
        layerView.transform = scale > 1 ? CGAffineTransform(scaleX: scale, y: scale) : .identity
    }

    private var filling = false

    /// QBB2-13: Apple's own fill (rotation handled by the layer).
    func setFill(_ on: Bool) {
        filling = on
        if on { layerView.transform = .identity }
        // QBB2-65: a short smooth change, like the VLC side's spring.
        let gravity: AVLayerVideoGravity = on ? .resizeAspectFill : .resizeAspect
        guard layerView.playerLayer.videoGravity != gravity else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(UIAccessibility.isReduceMotionEnabled ? 0 : 0.3)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        layerView.playerLayer.videoGravity = gravity
        CATransaction.commit()
    }

    func captureFrame() async -> UIImage? {
        guard let asset = item?.asset else { return nil }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1920, height: 1080)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        guard let cg = try? await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - QBB2-30: the real format of what plays (HDR10 / HLG / Dolby Vision / Atmos)

extension NativeEngine {
    /// Reads the playing video and sound tracks' formats with async loads only (never the blocking `.tracks`), on
    /// the main actor between awaits, so nothing waits on the main thread. The badges follow when it is done.
    fileprivate func readFormat() {
        guard let item, !shut else { return }
        formatTask?.cancel()
        formatTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let facts = await self.loadFormatFacts(item)
            guard !Task.isCancelled, !self.shut, self.item === item else { return }
            self.formatFacts = facts
            self.applyFormat()
        }
    }

    fileprivate func applyFormat() {
        guard !shut else { return }
        let b = NowPlayingBadges.make(video: formatFacts?.video, audio: formatFacts?.audio, engine: .native,
                                      hdrEligible: HDRSupport.eligible)
        if b != nowPlaying {
            nowPlaying = b
            onChange?()
        }
    }

    private func loadFormatFacts(_ item: AVPlayerItem) async -> (video: VideoFormatFacts?, audio: AudioFormatFacts?) {
        // The tracks that play now (the item's enabled tracks: the chosen sound, and HLS's current variant), else
        // the file's first ones.
        var videoTrack: AVAssetTrack?
        var audioTrack: AVAssetTrack?
        for t in item.tracks where t.isEnabled {
            guard let at = t.assetTrack else { continue }
            if at.mediaType == .video, videoTrack == nil { videoTrack = at }
            if at.mediaType == .audio, audioTrack == nil { audioTrack = at }
        }
        let asset = item.asset
        if videoTrack == nil { videoTrack = try? await asset.loadTracks(withMediaType: .video).first }
        if audioTrack == nil { audioTrack = try? await asset.loadTracks(withMediaType: .audio).first }
        if Task.isCancelled { return (nil, nil) }

        var video: VideoFormatFacts?
        if let v = videoTrack, let loaded = try? await v.load(.formatDescriptions, .mediaCharacteristics) {
            var f = VideoFormatFacts()
            f.hdrCharacteristic = loaded.1.contains(.containsHDRVideo)
            if let d = loaded.0.first {
                f.codec = Self.fourCC(CMFormatDescriptionGetMediaSubType(d))
                f.transfer = CMFormatDescriptionGetExtension(d, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
                if let atoms = CMFormatDescriptionGetExtension(d, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] {
                    for key in ["dvcC", "dvvC", "dvwC"] {
                        guard let data = atoms[key] as? Data else { continue }
                        f.hasDolbyVisionBox = true
                        if let c = DolbyVisionConfig.parse(data) { f.dolbyVision = c }
                    }
                }
            }
            video = f
        }
        // HLS with no readable track format: the playlist's VIDEO-RANGE of the variant showing now (same height),
        // or the one range every variant shares.
        if video?.transfer == nil, video?.dolbyVision == nil, let urlAsset = asset as? AVURLAsset,
           video == nil || urlAsset.url.path.lowercased().contains(".m3u8"),
           let variants = try? await urlAsset.load(.variants), !variants.isEmpty {
            let height = item.presentationSize.height
            let withVideo = variants.compactMap(\.videoAttributes)
            let ranges = Set(withVideo.map { $0.videoRange.rawValue })
            var range: String?
            if ranges.count == 1 { range = ranges.first }
            else if height > 0, let m = withVideo.first(where: { abs($0.presentationSize.height - height) < 2 }) { range = m.videoRange.rawValue }
            if let range {
                var f = video ?? VideoFormatFacts()
                f.hlsRange = range
                video = f
            }
        }
        if Task.isCancelled { return (nil, nil) }

        var audio: AudioFormatFacts?
        if let a = audioTrack, let descs = try? await a.load(.formatDescriptions), let d = descs.first {
            var f = AudioFormatFacts()
            let codec = Self.fourCC(CMFormatDescriptionGetMediaSubType(d))
            f.codec = codec
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d) {
                f.channels = Int(asbd.pointee.mChannelsPerFrame)
            }
            if codec == "ec-3" {
                var size = 0
                if let cookie = CMAudioFormatDescriptionGetMagicCookie(d, sizeOut: &size), size > 0 {
                    f.joc = EC3Config.hasJOC(Data(bytes: cookie, count: size))
                }
            }
            f.name = audioTracks.first { $0.id == currentAudio }?.name
            audio = f
        }
        return (video, audio)
    }

    fileprivate static func fourCC(_ code: FourCharCode) -> String {
        let shifts: [UInt32] = [24, 16, 8, 0]
        let bytes = shifts.map { UInt8(truncatingIfNeeded: code >> $0) }
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}

// MARK: - QBB2-22: system Picture in Picture (AVPlayer only; VLC draws with OpenGL into its own view and has no
// AVPlayerLayer, so it cannot hand its picture to the system window cleanly).

extension NativeEngine {
    /// The phone can show Picture in Picture.
    static var pipSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// Made once the layer shows the film (the system needs the layer on screen to judge it possible).
    func preparePiP() {
        guard Self.pipSupported, pip == nil, !shut else { return }
        guard let c = AVPictureInPictureController(playerLayer: layerView.playerLayer) else { return }
        c.canStartPictureInPictureAutomaticallyFromInline = false
        pip = c
        pipObservation = c.observe(\.isPictureInPictureActive, options: [.new]) { [weak self] ctrl, _ in
            let on = ctrl.isPictureInPictureActive
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pipChanged(on) } }
        }
    }

    var pipActive: Bool { pip?.isPictureInPictureActive == true }

    /// Starts or stops it; false when the system says it is not possible now.
    @discardableResult
    func togglePiP() -> Bool {
        if pip == nil { preparePiP() }
        guard let c = pip else { return false }
        if c.isPictureInPictureActive { c.stopPictureInPicture(); return true }
        guard c.isPictureInPicturePossible else { return false }
        c.startPictureInPicture()
        return true
    }

    private func pipChanged(_ on: Bool) {
        onPiPChange?(on)
    }
}
