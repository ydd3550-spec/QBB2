import Foundation

// QBB2-30: real HDR / Dolby Vision / Atmos. What the picture and the sound really are (read from the playing
// file's own track format, never from its name), which engine can show them, and the opt-in "HDR / Dolby أولاً"
// order. All pure: the app reads the formats (AVFoundation, async) and hands the plain facts here.

/// The picture's light range.
public enum DynamicRange: String, Equatable, Sendable {
    case sdr, hdr, hdr10, hlg, dolbyVision

    public var isHDR: Bool { self != .sdr }

    /// The badge text ("Dolby Vision", "HDR10", "HLG", "HDR"); nil for SDR.
    public var badge: String? {
        switch self {
        case .sdr: nil
        case .hdr: "HDR"
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }

    /// The short tag of a source row ("DV" / "HDR"), as the list always showed it.
    public var shortTag: String? {
        switch self {
        case .sdr: nil
        case .dolbyVision: "DV"
        default: "HDR"
        }
    }
}

/// A Dolby Vision configuration box (`dvcC` / `dvvC`): version (2 bytes), then profile (7 bits), level (6 bits),
/// rpu / el / bl present (1 bit each), then the base layer's compatibility id (4 bits).
public struct DolbyVisionConfig: Equatable, Sendable {
    public let profile: Int
    public let level: Int
    public let compatibility: Int

    public init(profile: Int, level: Int, compatibility: Int) {
        self.profile = profile
        self.level = level
        self.compatibility = compatibility
    }

    /// Reads the box's payload (or the whole box with its 8-byte size + type head).
    public static func parse(_ data: Data) -> DolbyVisionConfig? {
        var b = [UInt8](data)
        if b.count >= 8, let t = String(bytes: b[4..<8], encoding: .ascii), t == "dvcC" || t == "dvvC" || t == "dvwC" {
            b.removeFirst(8)
        }
        guard b.count >= 5 else { return nil }
        let profile = Int(b[2] >> 1)
        let level = Int((b[2] & 0x01) << 5) | Int(b[3] >> 3)
        let compatibility = Int(b[4] >> 4)
        guard profile <= 20 else { return nil }
        return DolbyVisionConfig(profile: profile, level: level, compatibility: compatibility)
    }

    /// The profiles an iPhone shows as real Dolby Vision through AVPlayer: 5, 8.4 (HLG base) and 10. Others
    /// (8.1, 8.2, 7) show their HDR10 / SDR base layer, so they are not called Dolby Vision.
    public var playsAsDolbyVisionOnPhone: Bool {
        switch profile {
        case 5, 10: true
        case 8: compatibility == 4
        default: false
        }
    }

    /// The base layer's range when the Dolby Vision layer itself is not shown.
    public var baseRange: DynamicRange {
        switch compatibility {
        case 1, 6: .hdr10
        case 4: .hlg
        case 2: .sdr
        default: profile == 5 ? .dolbyVision : .hdr
        }
    }
}

/// What the playing video track says about itself (all optional; the app fills what it could read).
public struct VideoFormatFacts: Equatable, Sendable {
    /// Sample entry four-char code ("hvc1", "hev1", "dvh1", "dvhe", "avc1").
    public var codec: String?
    /// The transfer function the format names ("SMPTE_ST_2084_PQ", "ITU_R_2100_HLG", "ITU_R_709_2").
    public var transfer: String?
    /// The Dolby Vision box in the sample entry, when there is one.
    public var dolbyVision: DolbyVisionConfig?
    /// A Dolby Vision box was there but could not be read.
    public var hasDolbyVisionBox = false
    /// The track says "contains HDR video" (AVMediaCharacteristic).
    public var hdrCharacteristic = false
    /// HLS: the playing variant's VIDEO-RANGE ("PQ", "HLG", "SDR") and its codecs ("dvh1", "hvc1").
    public var hlsRange: String?
    public var hlsCodecs: [String] = []

    public init(codec: String? = nil, transfer: String? = nil, dolbyVision: DolbyVisionConfig? = nil,
                hasDolbyVisionBox: Bool = false, hdrCharacteristic: Bool = false, hlsRange: String? = nil,
                hlsCodecs: [String] = []) {
        self.codec = codec
        self.transfer = transfer
        self.dolbyVision = dolbyVision
        self.hasDolbyVisionBox = hasDolbyVisionBox
        self.hdrCharacteristic = hdrCharacteristic
        self.hlsRange = hlsRange
        self.hlsCodecs = hlsCodecs
    }

    public var isEmpty: Bool {
        codec == nil && transfer == nil && dolbyVision == nil && !hasDolbyVisionBox && !hdrCharacteristic
            && hlsRange == nil && hlsCodecs.isEmpty
    }
}

/// What the playing sound track says about itself.
public struct AudioFormatFacts: Equatable, Sendable {
    /// Four-char code ("ec-3", "ac-3", "aac ", "mp4a").
    public var codec: String?
    public var channels: Int?
    /// The E-AC-3 config box (`dec3`) says the stream carries Dolby Atmos (JOC) objects.
    public var joc = false
    /// The track's display name ("English Atmos").
    public var name: String?

    public init(codec: String? = nil, channels: Int? = nil, joc: Bool = false, name: String? = nil) {
        self.codec = codec
        self.channels = channels
        self.joc = joc
        self.name = name
    }
}

/// Reads E-AC-3's `dec3` box (ETSI TS 102 366 Annex F): after the substreams, `flag_ec3_extension_type_a` set means
/// Dolby Atmos (JOC) objects are carried.
public enum EC3Config {
    public static func hasJOC(_ data: Data) -> Bool {
        var b = [UInt8](data)
        if b.count >= 8, let t = String(bytes: b[4..<8], encoding: .ascii), t == "dec3" { b.removeFirst(8) }
        var r = BitReader(b)
        guard r.read(13) != nil, let n = r.read(3) else { return false }
        for _ in 0...n {
            guard r.read(2) != nil, r.read(5) != nil, r.read(1) != nil, r.read(1) != nil, r.read(3) != nil,
                  r.read(3) != nil, r.read(1) != nil, r.read(3) != nil, let dep = r.read(4) else { return false }
            if dep > 0 { guard r.read(9) != nil else { return false } } else { guard r.read(1) != nil else { return false } }
        }
        guard r.read(7) != nil, let flag = r.read(1) else { return false }
        return flag == 1
    }

    struct BitReader {
        let bytes: [UInt8]
        var pos = 0
        init(_ b: [UInt8]) { bytes = b }
        mutating func read(_ n: Int) -> Int? {
            guard pos + n <= bytes.count * 8 else { return nil }
            var v = 0
            for _ in 0..<n {
                let bit = (bytes[pos / 8] >> (7 - UInt8(pos % 8))) & 1
                v = (v << 1) | Int(bit)
                pos += 1
            }
            return v
        }
    }
}

public enum MediaFormat {
    static let dolbyVisionCodecs: Set<String> = ["dvh1", "dvhe", "dva1", "dvav", "dav1"]

    /// The picture's real range from its track facts. Dolby Vision only when the sample entry itself is Dolby
    /// Vision (dvh1 / dvhe) or its box names a profile an iPhone shows as Dolby Vision (5, 8.4, 10).
    public static func range(_ v: VideoFormatFacts) -> DynamicRange {
        let codec = v.codec?.lowercased()
        let hlsCodecs = v.hlsCodecs.map { $0.lowercased().prefix(4) }.map(String.init)
        if let codec, dolbyVisionCodecs.contains(codec) { return .dolbyVision }
        if let dv = v.dolbyVision, dv.playsAsDolbyVisionOnPhone { return .dolbyVision }
        if hlsCodecs.contains(where: { dolbyVisionCodecs.contains($0) }) { return .dolbyVision }
        let t = (v.transfer ?? "").uppercased()
        if t.contains("2084") || t.contains("PQ") { return .hdr10 }
        if t.contains("HLG") || t.contains("B67") { return .hlg }
        switch (v.hlsRange ?? "").uppercased() {
        case "PQ": return .hdr10
        case "HLG": return .hlg
        default: break
        }
        if let dv = v.dolbyVision, dv.baseRange.isHDR { return dv.baseRange == .dolbyVision ? .hdr : dv.baseRange }
        if v.hdrCharacteristic || v.hasDolbyVisionBox { return .hdr }
        return .sdr
    }

    /// Dolby Atmos: E-AC-3 whose config says JOC, or a track the file itself names "Atmos". (In HLS a JOC
    /// rendition says CHANNELS="16/JOC", read as 16 channels.)
    public static func isAtmos(_ a: AudioFormatFacts) -> Bool {
        if (a.name ?? "").lowercased().contains("atmos") { return true }
        let c = (a.codec ?? "").lowercased()
        guard c == "ec-3" || c == "ec+3" || c == "eac3" else { return false }
        return a.joc || (a.channels ?? 0) >= 12
    }
}

/// What the player shows about the picture and the sound now playing. Only claims what is really rendered:
/// nothing at all for VLC (it shows HDR as SDR and Atmos as plain sound), and HDR only when the phone can show it.
public struct NowPlayingBadges: Equatable, Sendable {
    public var range: DynamicRange = .sdr
    public var atmos = false
    /// More than two sound channels reach the system (5.1 / 7.1 / Atmos): spatial audio is real.
    public var multichannel = false

    public init(range: DynamicRange = .sdr, atmos: Bool = false, multichannel: Bool = false) {
        self.range = range
        self.atmos = atmos
        self.multichannel = multichannel
    }

    public static let none = NowPlayingBadges()

    public var video: String? { range.badge }
    public var audio: String? { atmos ? "Atmos" : nil }

    public static func make(video: VideoFormatFacts?, audio: AudioFormatFacts?, engine: EngineChoice,
                            hdrEligible: Bool) -> NowPlayingBadges {
        guard engine == .native else { return .none }
        var out = NowPlayingBadges()
        if hdrEligible, let video { out.range = MediaFormat.range(video) }
        if let audio {
            out.atmos = MediaFormat.isAtmos(audio)
            out.multichannel = out.atmos || (audio.channels ?? 0) > 2
        }
        return out
    }
}

// MARK: - What a source's own words say (labels only)

/// The source's name, read for picture range and sound words. These are only what the file's name claims.
public enum NameFormat {
    public enum Sound: String, Equatable, Sendable { case atmos, ch71, ch51 }

    static func padded(_ label: String) -> String {
        " " + label.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init).joined(separator: " ") + " "
    }

    public static func range(_ label: String) -> DynamicRange {
        let t = padded(label)
        if t.contains(" dv ") || t.contains(" dovi ") || t.contains(" dolby vision ") || t.contains(" dolbyvision ") { return .dolbyVision }
        if t.contains(" hdr10plus ") || t.contains(" hdr10 ") || t.contains(" hdr ") { return .hdr10 }
        if t.contains(" hlg ") { return .hlg }
        return .sdr
    }

    public static func sound(_ label: String) -> Sound? {
        let l = label.lowercased()
        if l.contains("atmos") { return .atmos }
        func has(_ a: String, _ b: String) -> Bool {
            let pattern = "(^|[^0-9])" + a + "[ ._]?" + b + "([^0-9]|$)"
            return l.range(of: pattern, options: .regularExpression) != nil
        }
        if has("7", "1") { return .ch71 }
        if has("5", "1") { return .ch51 }
        return nil
    }
}

// MARK: - Engine by the probed type (QBB2-30)

extension EngineChoice {
    /// Containers AVPlayer never opens (VLC's), whatever type the host claims.
    static let vlcOnlyExtensions: Set<String> = ["mkv", "mk3d", "webm", "avi", "ts", "m2ts", "mts", "flv", "wmv", "ogv", "divx", "rmvb"]

    /// The kind the host gave, without its parameters, lowercased ("video/mp4").
    public static func kind(_ contentType: String?) -> String {
        (contentType ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    /// True when the host's type is one AVPlayer opens (MP4 / QuickTime / HLS).
    public static func nativeType(_ contentType: String?) -> Bool {
        let k = kind(contentType)
        return ["video/mp4", "video/quicktime", "video/x-m4v", "application/vnd.apple.mpegurl", "application/x-mpegurl",
                "audio/mpegurl", "audio/x-mpegurl"].contains(k)
    }

    /// The link's file name first (as before); a link whose name says nothing (no extension, debrid / CDN links)
    /// goes to AVPlayer when the quick check's type is MP4 / QuickTime / HLS. A name that says MKV, AVI, TS ...
    /// always stays with VLC. AVPlayer failing still falls back to VLC (the controller does that).
    public static func pick(url: URL, contentType: String?, nativeFailed: Bool = false) -> EngineChoice {
        let byName = pick(url: url, nativeFailed: nativeFailed)
        if byName == .native || nativeFailed { return byName }
        if vlcOnlyExtensions.contains(url.pathExtension.lowercased()) { return .vlc }
        return nativeType(contentType) ? .native : .vlc
    }

    /// AVPlayer was chosen only because of the host's type (the name said nothing): the controller gives it a
    /// shorter wait before VLC takes over.
    public static func byTypeOnly(url: URL, contentType: String?) -> Bool {
        pick(url: url) == .vlc && pick(url: url, contentType: contentType) == .native
    }
}

// MARK: - "HDR / Dolby أولاً" (opt-in)

public enum HDRFirst {
    /// A source whose name says HDR / Dolby Vision and that AVPlayer opens (MP4 / HLS), so the HDR is real.
    public static func isRealHDR(_ s: AddonStream, contentType: String?) -> Bool {
        NameFormat.range(s.label).isHDR && EngineChoice.pick(url: s.url, contentType: contentType) == .native
    }

    /// With the switch on and a phone that shows HDR: the real-HDR sources go first (their own order kept). A
    /// dubbed one never jumps over the sound he wants. Off (the default), or a phone without HDR: unchanged.
    public static func order(_ rows: [SourceRow], on: Bool, hdrEligible: Bool, original: String?,
                             contentTypes: [URL: String] = [:]) -> [SourceRow] {
        guard on, hdrEligible else { return rows }
        let firstAudio = rows.first.map { StreamRanker.audio(of: $0.stream, original: original) }
        let lift = rows.filter { r in
            guard isRealHDR(r.stream, contentType: contentTypes[r.url]) else { return false }
            let a = StreamRanker.audio(of: r.stream, original: original)
            return a != .dubbed || firstAudio == .dubbed
        }
        guard !lift.isEmpty else { return rows }
        let ids = Set(lift.map(\.id))
        return lift + rows.filter { !ids.contains($0.id) }
    }
}

// MARK: - Compare card (light)

/// One column of the "قارن" card: only what is already known about the source (its words, size, the quick
/// check's type), no video is read.
public struct SourceFacts: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// AVPlayer opens it and the phone shows HDR: the HDR is real.
        case realHDR
        /// The name says HDR but it goes to VLC: it plays as SDR.
        case toSDR
        /// AVPlayer would open it but this phone / screen does not show HDR now.
        case noHDRScreen
        /// A plain (SDR) source.
        case sdr
    }

    public let quality: String?
    public let range: DynamicRange
    public let sound: NameFormat.Sound?
    public let size: Int64?
    public let engine: EngineChoice
    public let outcome: Outcome

    public static func of(_ row: SourceRow, contentType: String?, hdrEligible: Bool) -> SourceFacts {
        let range = NameFormat.range(row.stream.label)
        let engine = EngineChoice.pick(url: row.url, contentType: contentType)
        let outcome: Outcome
        if !range.isHDR { outcome = .sdr }
        else if engine == .vlc { outcome = .toSDR }
        else { outcome = hdrEligible ? .realHDR : .noHDRScreen }
        return SourceFacts(quality: row.qualityLabel, range: range, sound: NameFormat.sound(row.stream.label), size: row.size,
                           engine: engine, outcome: outcome)
    }
}
