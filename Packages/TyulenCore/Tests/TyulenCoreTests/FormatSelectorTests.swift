import XCTest
@testable import TyulenCore

final class FormatSelectorTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
            "missing fixture \(name).json"
        )
        return try Data(contentsOf: url)
    }

    func testYouTubeSelectsAdaptiveH264OptionsAndM4AAudio() throws {
        let info = try MediaInfo(jsonData: try fixture("youtube"))
        let selection = FormatSelector.options(for: info)

        XCTAssertEqual(selection.videoOptions.map(\.title),
                       ["1080p", "720p", "480p", "360p", "240p", "144p"])
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.needsMerge })
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.container == "mp4" })
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.videoCodec == "H.264" })
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.audioCodec == "AAC" })
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.tracks.count == 2 })

        let best = try XCTUnwrap(selection.videoOptions.first)
        XCTAssertEqual(best.id, "video:137+140:mp4")
        XCTAssertEqual(best.height, 1080)
        XCTAssertEqual(best.tracks.map(\.formatID), ["137", "140"])
        XCTAssertEqual(best.audioBitrateKbps, 130)
        XCTAssertEqual(best.expectedBytes, 80_911_999 + 3_449_447)
        XCTAssertEqual(best.kind, .video)

        // No webm/av1/vp9, no HLS variants, no DRC duplicates.
        let allTrackIDs = selection.videoOptions.flatMap { $0.tracks.map(\.formatID) }
        XCTAssertFalse(allTrackIDs.contains("270")) // HLS avc1
        XCTAssertFalse(allTrackIDs.contains("399")) // AV1
        XCTAssertFalse(allTrackIDs.contains("248")) // VP9 webm
        XCTAssertFalse(allTrackIDs.contains("140-drc"))

        XCTAssertEqual(selection.audioOptions.count, 1)
        let audio = try XCTUnwrap(selection.audioOptions.first)
        XCTAssertEqual(audio.id, "audio:140:m4a")
        XCTAssertEqual(audio.kind, .audio)
        XCTAssertEqual(audio.title, "M4A")
        XCTAssertEqual(audio.container, "m4a")
        XCTAssertEqual(audio.audioCodec, "AAC")
        XCTAssertEqual(audio.audioBitrateKbps, 130)
        XCTAssertEqual(audio.expectedBytes, 3_449_447)
        XCTAssertFalse(audio.needsMerge)
        XCTAssertEqual(audio.tracks.map(\.formatID), ["140"])

        XCTAssertEqual(selection.defaultKind, .video)
        XCTAssertEqual(selection.defaultOption?.id, "video:137+140:mp4")
    }

    func testSoundCloudHLSOnlyYieldsM4AAudio() throws {
        let info = try MediaInfo(jsonData: try fixture("soundcloud"))
        let selection = FormatSelector.options(for: info)

        XCTAssertTrue(selection.videoOptions.isEmpty)
        XCTAssertEqual(selection.audioOptions.count, 1)
        let audio = try XCTUnwrap(selection.audioOptions.first)
        XCTAssertEqual(audio.id, "audio:hls_aac_160k:m4a")
        XCTAssertEqual(audio.title, "M4A")
        XCTAssertEqual(audio.container, "m4a")
        XCTAssertEqual(audio.audioCodec, "AAC")
        XCTAssertEqual(audio.audioBitrateKbps, 160)
        XCTAssertEqual(audio.expectedBytes, 4_277_720)
        XCTAssertEqual(audio.tracks.map(\.formatID), ["hls_aac_160k"])
        XCTAssertEqual(selection.defaultKind, .audio)
        XCTAssertEqual(selection.option(id: audio.id), audio)
        XCTAssertNil(selection.option(id: "nope"))
    }

    func testTikTokPrefersH264AtEqualHeightAndKeepsBestProgressive() throws {
        let info = try MediaInfo(jsonData: try fixture("tiktok"))
        let selection = FormatSelector.options(for: info)

        XCTAssertEqual(selection.videoOptions.map(\.title), ["1080p", "720p", "540p"])
        XCTAssertTrue(selection.videoOptions.allSatisfy { !$0.needsMerge })
        XCTAssertTrue(selection.videoOptions.allSatisfy { $0.tracks.count == 1 })

        let best = try XCTUnwrap(selection.videoOptions.first)
        XCTAssertEqual(best.id, "video:bytevc1_1080p_123458:mp4") // higher bitrate of the two 1080p HEVC files
        XCTAssertEqual(best.videoCodec, "HEVC")
        XCTAssertEqual(best.audioCodec, "AAC")
        XCTAssertEqual(best.expectedBytes, 3_420_000)

        let p720 = try XCTUnwrap(selection.videoOptions.first { $0.title == "720p" })
        XCTAssertEqual(p720.videoCodec, "H.264")
        XCTAssertEqual(p720.tracks.map(\.formatID), ["h264_720p_123459"])

        XCTAssertEqual(selection.audioOptions.count, 1)
        let audio = try XCTUnwrap(selection.audioOptions.first)
        XCTAssertEqual(audio.id, "audio:audio:m4a")
        XCTAssertEqual(audio.audioCodec, "AAC")
        XCTAssertEqual(audio.audioBitrateKbps, 128)
        XCTAssertEqual(audio.expectedBytes, 230_400)
    }

    func testDirectFileLinkIsOffered() throws {
        let info = try MediaInfo(jsonData: try fixture("direct"))
        let selection = FormatSelector.options(for: info)
        XCTAssertTrue(selection.audioOptions.isEmpty)
        XCTAssertEqual(selection.videoOptions.count, 1)
        let option = try XCTUnwrap(selection.videoOptions.first)
        XCTAssertEqual(option.id, "file:mp4:mp4")
        XCTAssertEqual(option.title, "MP4")
        XCTAssertEqual(option.container, "mp4")
        XCTAssertEqual(option.tracks.map(\.formatID), ["mp4"])
        XCTAssertFalse(option.needsMerge)
    }

    func testProgressiveFileWinsOverAdaptiveAtSameHeight() {
        let formats = [
            MediaFormat(id: "a140", ext: "m4a", vcodec: "none", acodec: "mp4a.40.2", abr: 128, size: 1_000, proto: "https"),
            MediaFormat(id: "v720", ext: "mp4", vcodec: "avc1.4d401f", acodec: "none", height: 720, tbr: 2000, size: 10_000, proto: "https"),
            MediaFormat(id: "p720", ext: "mp4", vcodec: "avc1.4d401f", acodec: "mp4a.40.2", height: 720, tbr: 2500, size: 12_000, proto: "https"),
        ]
        let selection = FormatSelector.options(formats: formats)
        XCTAssertEqual(selection.videoOptions.count, 1)
        XCTAssertEqual(selection.videoOptions.first?.id, "video:p720:mp4")
        XCTAssertFalse(selection.videoOptions.first?.needsMerge ?? true)
        XCTAssertEqual(selection.audioOptions.first?.id, "audio:a140:m4a")
    }

    func testNoAdaptiveOptionsWithoutAACAudio() {
        let formats = [
            MediaFormat(id: "v1080", ext: "mp4", vcodec: "avc1", acodec: "none", height: 1080, tbr: 3000, size: 50_000, proto: "https"),
            MediaFormat(id: "a251", ext: "webm", vcodec: "none", acodec: "opus", abr: 128, size: 500, proto: "https"),
        ]
        let selection = FormatSelector.options(formats: formats)
        XCTAssertTrue(selection.videoOptions.isEmpty)
        XCTAssertTrue(selection.audioOptions.isEmpty)
        XCTAssertTrue(selection.isEmpty)
        XCTAssertNil(selection.defaultKind)
    }

    func testHeightCapAndFallbackAboveCap() {
        // 1080p and 720p are fine; 1440p AVC (rare) is skipped when something fits below the cap.
        let base = [
            MediaFormat(id: "a", ext: "m4a", vcodec: "none", acodec: "mp4a", abr: 128, size: 100, proto: "https"),
            MediaFormat(id: "v720", ext: "mp4", vcodec: "avc1", acodec: "none", height: 720, tbr: 1000, size: 1_000, proto: "https"),
            MediaFormat(id: "v1440", ext: "mp4", vcodec: "avc1", acodec: "none", height: 1440, tbr: 5000, size: 9_000, proto: "https"),
        ]
        let selection = FormatSelector.options(formats: base)
        XCTAssertEqual(selection.videoOptions.map(\.title), ["720p"])

        // Only a progressive file above the cap exists: still offer it rather than nothing.
        let only4k = [
            MediaFormat(id: "p1440", ext: "mp4", vcodec: "h264", acodec: "aac", height: 1440, tbr: 6000, size: 9_000, proto: "https"),
        ]
        let fallback = FormatSelector.options(formats: only4k)
        XCTAssertEqual(fallback.videoOptions.map(\.title), ["1440p"])
        XCTAssertEqual(fallback.videoOptions.first?.videoCodec, "H.264")
    }

    func testAudioContainerOrderAndPlainFileLinks() {
        let formats = [
            MediaFormat(id: "m4a_hi", ext: "m4a", vcodec: "none", acodec: "mp4a.40.2", abr: 256, size: 400, proto: "https"),
            MediaFormat(id: "m4a_hls", ext: "m4a", vcodec: "none", acodec: "mp4a.40.2", abr: 256, size: 400, proto: "m3u8_native"),
            MediaFormat(id: "mp3_320", ext: "mp3", vcodec: "none", acodec: "mp3", abr: 320, size: 500, proto: "https"),
            MediaFormat(id: "flac", ext: "flac", vcodec: "none", acodec: "flac", abr: 900, size: 2_000, proto: "https"),
            MediaFormat(id: "webm_opus", ext: "webm", vcodec: "none", acodec: "opus", abr: 160, size: 300, proto: "https"),
        ]
        let selection = FormatSelector.options(formats: formats)
        XCTAssertEqual(selection.audioOptions.map(\.title), ["M4A", "MP3", "FLAC"])
        XCTAssertEqual(selection.audioOptions.first?.id, "audio:m4a_hi:m4a") // https beats HLS at equal bitrate
        XCTAssertEqual(selection.audioOptions[1].id, "audio:mp3_320:mp3")
        XCTAssertEqual(selection.audioOptions[2].id, "audio:flac:flac")
        XCTAssertEqual(selection.audioOptions[1].audioBitrateKbps, 320)

        // Generic extractor file link (no codec info).
        let plain = [MediaFormat(id: "mp3", ext: "mp3", vcodec: "none", acodec: "none", proto: "https")]
        let plainSelection = FormatSelector.options(formats: plain)
        XCTAssertTrue(plainSelection.videoOptions.isEmpty)
        XCTAssertEqual(plainSelection.audioOptions.map(\.id), ["file:mp3:mp3"])
        XCTAssertEqual(plainSelection.audioOptions.first?.audioCodec, "MP3")
    }

    func testDRMInfoYieldsNoOptions() {
        let info = MediaInfo(
            id: "x", title: "DRM",
            formats: [MediaFormat(id: "a", ext: "m4a", vcodec: "none", acodec: "mp4a", abr: 128, size: 100)],
            hasDRM: true
        )
        XCTAssertTrue(FormatSelector.options(for: info).isEmpty)
    }

    func testOptionIDsAreUnique() throws {
        for name in ["youtube", "soundcloud", "tiktok", "direct"] {
            let info = try MediaInfo(jsonData: try fixture(name))
            let selection = FormatSelector.options(for: info)
            let ids = (selection.videoOptions + selection.audioOptions).map(\.id)
            XCTAssertEqual(ids.count, Set(ids).count, "duplicate option ids in \(name)")
            // Codable round trip (jobs persist an option snapshot in memory/state).
            let data = try JSONEncoder().encode(selection)
            let decoded = try JSONDecoder().decode(FormatSelection.self, from: data)
            XCTAssertEqual(decoded, selection)
        }
    }
}
