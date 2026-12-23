import XCTest
@testable import TyulenCore

final class FilenameTests: XCTestCase {
    private func option(kind: MediaKind, title: String) -> DownloadOption {
        DownloadOption(
            id: "x", kind: kind, title: title, container: kind == .video ? "mp4" : "m4a",
            tracks: [TrackChoice(formatID: "f", ext: "mp4", expectedBytes: nil)]
        )
    }

    func testSanitizedReplacesPathCharacters() {
        XCTAssertEqual(FilenameBuilder.sanitized("A/B\\C:D*E?F\"G<H>I|J"), "A B C D E F G H I J")
        XCTAssertEqual(FilenameBuilder.sanitized("  multiple   spaces\nand\ttabs  "), "multiple spaces and tabs")
        XCTAssertEqual(FilenameBuilder.sanitized("...hidden..."), "hidden")
    }

    func testSanitizedLimitsLength() {
        let long = String(repeating: "a", count: 300)
        XCTAssertEqual(FilenameBuilder.sanitized(long, maxLength: 90).count, 90)
    }

    func testBaseNames() {
        XCTAssertEqual(FilenameBuilder.baseName(title: "Rick Astley - Never Gonna Give You Up",
                                                option: option(kind: .video, title: "1080p")),
                       "Rick Astley - Never Gonna Give You Up [1080p]")
        XCTAssertEqual(FilenameBuilder.baseName(title: "Forss - Flickermood",
                                                option: option(kind: .audio, title: "M4A")),
                       "Forss - Flickermood")
        XCTAssertEqual(FilenameBuilder.baseName(title: "   ", option: option(kind: .audio, title: "M4A")), "Аудио")
        XCTAssertEqual(FilenameBuilder.baseName(title: "///", option: option(kind: .video, title: "720p")), "Видео [720p]")
    }

    func testUniqueNameAvoidsCollisions() {
        var existing = Set<String>()
        let first = FilenameBuilder.uniqueName(base: "Clip [1080p]", ext: "mp4") { existing.contains($0) }
        XCTAssertEqual(first, "Clip [1080p].mp4")
        existing.insert(first)
        let second = FilenameBuilder.uniqueName(base: "Clip [1080p]", ext: "MP4") { existing.contains($0) }
        XCTAssertEqual(second, "Clip [1080p] (2).mp4")
        existing.insert(second)
        let third = FilenameBuilder.uniqueName(base: "Clip [1080p]", ext: "mp4") { existing.contains($0) }
        XCTAssertEqual(third, "Clip [1080p] (3).mp4")
    }
}
