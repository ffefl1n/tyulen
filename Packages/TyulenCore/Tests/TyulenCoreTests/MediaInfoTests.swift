import XCTest
@testable import TyulenCore

final class MediaInfoTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
            "missing fixture \(name).json"
        )
        return try Data(contentsOf: url)
    }

    func testParsesYouTubeFixture() throws {
        let data = try fixture("youtube")
        let info = try MediaInfo(jsonData: data)

        XCTAssertFalse(info.isPlaylist)
        XCTAssertFalse(info.hasDRM)
        XCTAssertEqual(info.id, "dQw4w9WgXcQ")
        XCTAssertEqual(info.title, "Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)")
        XCTAssertEqual(info.uploader, "Rick Astley")
        XCTAssertEqual(info.duration ?? 0, 213, accuracy: 0.01)
        XCTAssertEqual(info.extractor, "Youtube")
        XCTAssertEqual(info.webpageURL?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(info.thumbnailURL?.host, "i.ytimg.com")
        XCTAssertEqual(info.formats.count, 49)

        let storyboard = try XCTUnwrap(info.formats.first { $0.id == "sb3" })
        XCTAssertTrue(storyboard.isStoryboard)
        XCTAssertFalse(storyboard.hasVideo)
        XCTAssertFalse(storyboard.hasAudio)

        let audio = try XCTUnwrap(info.formats.first { $0.id == "140" })
        XCTAssertTrue(audio.hasAudio)
        XCTAssertFalse(audio.hasVideo)
        XCTAssertTrue(audio.isM4AAudio)
        XCTAssertTrue(audio.isDirect)
        XCTAssertEqual(audio.abr ?? 0, 129.502, accuracy: 0.01)
        XCTAssertEqual(audio.size, 3_449_447)

        let video = try XCTUnwrap(info.formats.first { $0.id == "137" })
        XCTAssertTrue(video.hasVideo)
        XCTAssertFalse(video.hasAudio)
        XCTAssertTrue(video.isAVC)
        XCTAssertEqual(video.height, 1080)
        XCTAssertEqual(video.size, 80_911_999)

        let drc = try XCTUnwrap(info.formats.first { $0.id == "140-drc" })
        XCTAssertTrue(drc.isDRC)

        let hls = try XCTUnwrap(info.formats.first { $0.id == "270" })
        XCTAssertTrue(hls.isHLS)
        XCTAssertFalse(hls.isDirect)
        XCTAssertTrue(hls.isAVC)
    }

    func testParsesSoundCloudFixture() throws {
        let info = try MediaInfo(jsonData: try fixture("soundcloud"))

        XCTAssertEqual(info.extractor, "Soundcloud")
        XCTAssertEqual(info.title, "Flickermood")
        XCTAssertEqual(info.uploader, "Forss")
        XCTAssertEqual(info.duration ?? 0, 213.886, accuracy: 0.01)
        XCTAssertEqual(info.formats.count, 2)
        let best = try XCTUnwrap(info.formats.first { $0.id == "hls_aac_160k" })
        XCTAssertTrue(best.isHLS)
        XCTAssertTrue(best.isM4AAudio)
        XCTAssertFalse(best.hasVideo)
        XCTAssertEqual(best.abr, 160)
        XCTAssertEqual(best.size, 4_277_720)
        XCTAssertEqual(best.ext, "m4a")
    }

    func testParsesDirectFileFixture() throws {
        let info = try MediaInfo(jsonData: try fixture("direct"))
        XCTAssertEqual(info.title, "sample-5s")
        XCTAssertEqual(info.extractor, "Generic")
        let format = try XCTUnwrap(info.formats.first)
        XCTAssertEqual(format.id, "mp4")
        XCTAssertFalse(format.hasVideo)
        XCTAssertFalse(format.hasAudio)
        XCTAssertTrue(format.isDirect)
    }

    func testParsesPlaylistEntries() throws {
        let json = """
        {
          "_type": "playlist",
          "id": "PL123",
          "title": "My playlist",
          "entries": [
            {"title": "First", "webpage_url": "https://www.youtube.com/watch?v=aaaaaaaaaaa"},
            {"title": "Second", "id": "bbbbbbbbbbb", "ie_key": "Youtube"},
            {"title": "Broken"}
          ]
        }
        """
        let info = try MediaInfo(jsonData: Data(json.utf8))
        XCTAssertTrue(info.isPlaylist)
        XCTAssertTrue(info.entries.count == 2)
        XCTAssertEqual(info.entries[0].url?.absoluteString, "https://www.youtube.com/watch?v=aaaaaaaaaaa")
        XCTAssertEqual(info.entries[1].url?.absoluteString, "https://www.youtube.com/watch?v=bbbbbbbbbbb")
    }

    func testDetectsDRMAndMissingMedia() throws {
        let drm = try MediaInfo(jsonData: Data(#"{"id": "x", "title": "DRM", "_has_drm": true, "formats": []}"#.utf8))
        XCTAssertTrue(drm.hasDRM)

        XCTAssertThrowsError(try MediaInfo(jsonData: Data("not json".utf8))) { error in
            XCTAssertEqual(error as? MediaInfoError, .invalidJSON)
        }
        XCTAssertThrowsError(try MediaInfo(jsonData: Data("{\"foo\": 1}".utf8))) { error in
            XCTAssertEqual(error as? MediaInfoError, .notMedia)
        }
    }

    func testParsesDRMFormatsIndividually() throws {
        let json = """
        {"id": "x", "title": "t", "formats": [
          {"format_id": "a", "ext": "mp4", "vcodec": "avc1", "acodec": "mp4a", "has_drm": true},
          {"format_id": "b", "ext": "mp4", "vcodec": "avc1", "acodec": "none", "height": 720}
        ]}
        """
        let info = try MediaInfo(jsonData: Data(json.utf8))
        XCTAssertEqual(info.formats.count, 2)
        XCTAssertTrue(info.formats[0].hasDRM)
        XCTAssertFalse(info.formats[1].hasDRM)
        let selection = FormatSelector.options(for: info)
        XCTAssertFalse(selection.videoOptions.contains { $0.tracks.contains { $0.formatID == "a" } })
    }
}
