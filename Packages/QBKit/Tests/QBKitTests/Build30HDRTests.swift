import XCTest
@testable import QBKit

/// QBB2-30: real HDR / Dolby Vision / Atmos badges, engine by the probed type, "HDR / Dolby أولاً" order, compare card.
final class Build30HDRTests: XCTestCase {
    private func s(_ url: String, _ title: String) -> AddonStream {
        AddonStream(url: URL(string: url)!, name: "", title: title, addonID: "A", addonName: "A")
    }

    // MARK: format → badge

    func testTransferFunctionGivesHDR10AndHLG() {
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "hvc1", transfer: "SMPTE_ST_2084_PQ")), .hdr10)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "hvc1", transfer: "ITU_R_2100_HLG")), .hlg)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "avc1", transfer: "ITU_R_709_2")), .sdr)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts()), .sdr)
    }

    func testDolbyVisionCodecAndProfiles() {
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "dvh1")), .dolbyVision)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "dvhe", transfer: "SMPTE_ST_2084_PQ")), .dolbyVision)
        // 8.4 in hvc1: real DV on a phone. 8.1 in hvc1: its HDR10 base (not called DV).
        let p84 = DolbyVisionConfig(profile: 8, level: 6, compatibility: 4)
        let p81 = DolbyVisionConfig(profile: 8, level: 6, compatibility: 1)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "hvc1", transfer: "ITU_R_2100_HLG", dolbyVision: p84)), .dolbyVision)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "hvc1", transfer: "SMPTE_ST_2084_PQ", dolbyVision: p81)), .hdr10)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(codec: "hvc1", dolbyVision: p81)), .hdr10)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(hlsCodecs: ["dvh1.08.06"])), .dolbyVision)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(hlsRange: "PQ")), .hdr10)
        XCTAssertEqual(MediaFormat.range(VideoFormatFacts(hdrCharacteristic: true)), .hdr)
    }

    func testDolbyVisionBoxParse() {
        // version 1.0, profile 5 level 6, rpu+bl, compatibility 0.
        let p5 = Data([0x01, 0x00, (5 << 1) | 0, (6 << 3) | 0b101, 0x00, 0, 0, 0])
        XCTAssertEqual(DolbyVisionConfig.parse(p5), DolbyVisionConfig(profile: 5, level: 6, compatibility: 0))
        XCTAssertEqual(DolbyVisionConfig.parse(p5)?.playsAsDolbyVisionOnPhone, true)
        // profile 8 level 33 (level spans two bytes), compatibility 1, with the 8-byte box head.
        let body: [UInt8] = [0x01, 0x00, (8 << 1) | 1, (1 << 3) | 0b101, 0x10, 0, 0, 0]
        let boxed = Data([0, 0, 0, 16] + Array("dvcC".utf8) + body)
        let c = DolbyVisionConfig.parse(boxed)
        XCTAssertEqual(c?.profile, 8)
        XCTAssertEqual(c?.level, 33)
        XCTAssertEqual(c?.compatibility, 1)
        XCTAssertEqual(c?.playsAsDolbyVisionOnPhone, false)
        XCTAssertNil(DolbyVisionConfig.parse(Data([1, 0])))
    }

    func testAtmosFromDec3AndNames() {
        // dec3: data_rate 13 bits, num_ind_sub 0, one substream (fscod..reserved, num_dep_sub 0, reserved 1 bit),
        // then reserved 7 bits + flag_ec3_extension_type_a + complexity index.
        func dec3(joc: Bool) -> Data {
            var bits: [Int] = []
            func put(_ v: Int, _ n: Int) { for i in (0..<n).reversed() { bits.append((v >> i) & 1) } }
            put(768, 13); put(0, 3)
            put(0, 2); put(16, 5); put(0, 1); put(0, 1); put(0, 3); put(7, 3); put(1, 1); put(0, 3); put(0, 4); put(0, 1)
            put(0, 7); put(joc ? 1 : 0, 1); put(joc ? 16 : 0, 8)
            while bits.count % 8 != 0 { bits.append(0) }
            var out: [UInt8] = []
            for i in stride(from: 0, to: bits.count, by: 8) { out.append(UInt8(bits[i..<i + 8].reduce(0) { $0 * 2 + $1 })) }
            return Data(out)
        }
        XCTAssertTrue(EC3Config.hasJOC(dec3(joc: true)))
        XCTAssertFalse(EC3Config.hasJOC(dec3(joc: false)))
        XCTAssertFalse(EC3Config.hasJOC(Data([0x01])))
        XCTAssertTrue(MediaFormat.isAtmos(AudioFormatFacts(codec: "ec-3", channels: 6, joc: true)))
        XCTAssertFalse(MediaFormat.isAtmos(AudioFormatFacts(codec: "ec-3", channels: 6)))
        XCTAssertTrue(MediaFormat.isAtmos(AudioFormatFacts(codec: "ec-3", channels: 16)))
        XCTAssertFalse(MediaFormat.isAtmos(AudioFormatFacts(codec: "aac ", channels: 16)))
        XCTAssertTrue(MediaFormat.isAtmos(AudioFormatFacts(codec: "mp4a", name: "English Dolby Atmos")))
    }

    func testBadgesOnlyForAVPlayerAndHDRPhone() {
        let hdr = VideoFormatFacts(codec: "dvh1")
        let atmos = AudioFormatFacts(codec: "ec-3", channels: 6, joc: true)
        let full = NowPlayingBadges.make(video: hdr, audio: atmos, engine: .native, hdrEligible: true)
        XCTAssertEqual(full.video, "Dolby Vision")
        XCTAssertEqual(full.audio, "Atmos")
        XCTAssertTrue(full.multichannel)
        // A phone that cannot show HDR now: no HDR claim, the sound stays.
        let dim = NowPlayingBadges.make(video: hdr, audio: atmos, engine: .native, hdrEligible: false)
        XCTAssertNil(dim.video)
        XCTAssertEqual(dim.audio, "Atmos")
        // VLC never claims anything.
        XCTAssertEqual(NowPlayingBadges.make(video: hdr, audio: atmos, engine: .vlc, hdrEligible: true), .none)
        // Stereo AAC SDR: nothing.
        let plain = NowPlayingBadges.make(video: VideoFormatFacts(codec: "avc1"), audio: AudioFormatFacts(codec: "aac ", channels: 2),
                                          engine: .native, hdrEligible: true)
        XCTAssertEqual(plain, .none)
        let surround = NowPlayingBadges.make(video: nil, audio: AudioFormatFacts(codec: "ac-3", channels: 6), engine: .native, hdrEligible: true)
        XCTAssertTrue(surround.multichannel)
        XCTAssertNil(surround.audio)
    }

    // MARK: routing by type

    func testRoutingByContentType() {
        let bare = URL(string: "https://cdn.example.com/dl/abc123")!
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "video/mp4"), .native)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "Video/QuickTime; charset=binary"), .native)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "application/vnd.apple.mpegurl"), .native)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "application/x-mpegURL"), .native)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "video/x-matroska"), .vlc)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "application/octet-stream"), .vlc)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: nil), .vlc)
        // A name that says MKV stays with VLC whatever the host claims; AVPlayer failed once: VLC.
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://x.y/film.mkv")!, contentType: "video/mp4"), .vlc)
        XCTAssertEqual(EngineChoice.pick(url: bare, contentType: "video/mp4", nativeFailed: true), .vlc)
        // The name still decides first (as before).
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://x.y/film.mp4")!, contentType: "video/x-matroska"), .native)
        XCTAssertTrue(EngineChoice.byTypeOnly(url: bare, contentType: "video/mp4"))
        XCTAssertFalse(EngineChoice.byTypeOnly(url: URL(string: "https://x.y/film.mp4")!, contentType: "video/mp4"))
    }

    // MARK: ranking

    func testHDRFirstOffKeepsOrder() {
        let rows = [s("https://h/a.mkv", "Film 1080p"), s("https://h/b.mp4", "Film 2160p DV HDR"), s("https://h/c.mkv", "Film 2160p DV")]
            .map(SourceList.row)
        XCTAssertEqual(HDRFirst.order(rows, on: false, hdrEligible: true, original: nil).map(\.url), rows.map(\.url))
        XCTAssertEqual(HDRFirst.order(rows, on: true, hdrEligible: false, original: nil).map(\.url), rows.map(\.url))
    }

    func testHDRFirstOnLiftsOnlyRealHDR() {
        let a = s("https://h/a.mkv", "Film 1080p")
        let b = s("https://h/c.mkv", "Film 2160p DV")          // MKV: VLC, SDR: not lifted
        let c = s("https://h/b.mp4", "Film 2160p HDR10")        // MP4 HDR: lifted
        let d = s("https://h/dl/xyz", "Film 2160p DV")          // no name, probed as HLS: lifted
        let rows = [a, b, c, d].map(SourceList.row)
        let out = HDRFirst.order(rows, on: true, hdrEligible: true, original: nil,
                                 contentTypes: [d.url: "application/vnd.apple.mpegurl"])
        XCTAssertEqual(out.map(\.url), [c.url, d.url, a.url, b.url])
    }

    func testHDRFirstNeverLiftsADubOverTheWantedSound() {
        let orig = s("https://h/a.mkv", "Film 1080p ENG")
        let dub = s("https://h/b.mp4", "Film 2160p HDR ITA Dubbed")
        let rows = [orig, dub].map(SourceList.row)
        XCTAssertEqual(HDRFirst.order(rows, on: true, hdrEligible: true, original: "en").map(\.url), [orig.url, dub.url])
    }

    // MARK: names and compare card

    func testNameFormat() {
        XCTAssertEqual(NameFormat.range("Film.2160p.DV.HDR.mkv"), .dolbyVision)
        XCTAssertEqual(NameFormat.range("Film 2160p HDR10+ x265"), .hdr10)
        XCTAssertEqual(NameFormat.range("Film HLG"), .hlg)
        XCTAssertEqual(NameFormat.range("Film 1080p WEB-DL"), .sdr)
        XCTAssertEqual(NameFormat.range("Film.DV.mkv").shortTag, "DV")
        XCTAssertEqual(NameFormat.sound("DDP5.1 Atmos"), .atmos)
        XCTAssertEqual(NameFormat.sound("TrueHD 7.1"), .ch71)
        XCTAssertEqual(NameFormat.sound("DDP5.1 H265"), .ch51)
        XCTAssertEqual(NameFormat.sound("AAC 2.0 x265"), nil)
        XCTAssertEqual(NameFormat.sound("1080p 10bit"), nil)
    }

    func testCompareFacts() {
        let mkv = SourceList.row(s("https://h/a.mkv", "Film 2160p DV Atmos 💾 20 GB"))
        let f = SourceFacts.of(mkv, contentType: nil, hdrEligible: true)
        XCTAssertEqual(f.quality, "4K")
        XCTAssertEqual(f.range, .dolbyVision)
        XCTAssertEqual(f.sound, .atmos)
        XCTAssertEqual(f.engine, .vlc)
        XCTAssertEqual(f.outcome, .toSDR)
        XCTAssertNotNil(f.size)
        let mp4 = SourceList.row(s("https://h/b.mp4", "Film 2160p HDR 5.1"))
        XCTAssertEqual(SourceFacts.of(mp4, contentType: nil, hdrEligible: true).outcome, .realHDR)
        XCTAssertEqual(SourceFacts.of(mp4, contentType: nil, hdrEligible: false).outcome, .noHDRScreen)
        let plain = SourceList.row(s("https://h/c.mkv", "Film 1080p"))
        XCTAssertEqual(SourceFacts.of(plain, contentType: nil, hdrEligible: true).outcome, .sdr)
    }
}
