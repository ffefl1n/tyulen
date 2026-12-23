import XCTest
@testable import TyulenCore

final class ErrorMessagesTests: XCTestCase {
    func testStripsANSIAndPrefix() {
        let clean = ErrorMessages.stripANSI("\u{001B}[0;31mERROR:\u{001B}[0m boom")
        XCTAssertEqual(clean, "ERROR: boom")
        XCTAssertEqual(ErrorMessages.friendly("\u{001B}[0;31mERROR: Unsupported URL: https://example.com/x\u{001B}[0m"),
                       "Этот сайт или ссылка не поддерживаются.")
    }

    func testDRM() {
        let message = ErrorMessages.friendly("ERROR: This video is DRM protected")
        XCTAssertTrue(message.contains("DRM"))
    }

    func testLoginAndGeo() {
        XCTAssertTrue(ErrorMessages.friendly("ERROR: Sign in to confirm you're not a bot").contains("вход"))
        XCTAssertTrue(ErrorMessages.friendly("ERROR: The uploader has not made this video available in your country")
            .contains("регионе"))
        XCTAssertEqual(ErrorMessages.friendly("ERROR: Private video. Sign in if you've been granted access"), "Это приватное видео.")
    }

    func testNetwork() {
        let message = ErrorMessages.friendly("ERROR: Unable to download webpage: timed out")
        XCTAssertTrue(message.hasPrefix("Ошибка сети:"))
        XCTAssertTrue(message.contains("timed out"))
    }

    func testRequestedFormatUnavailable() {
        XCTAssertTrue(ErrorMessages.friendly("ERROR: Requested format is not available. Use --list-formats")
            .contains("формат больше недоступен"))
    }

    func testFallbackShortensLongMessages() {
        let long = "ERROR: " + String(repeating: "x", count: 500)
        let message = ErrorMessages.friendly(long)
        XCTAssertEqual(message.count, 261)
        XCTAssertTrue(message.hasSuffix("…"))
        XCTAssertEqual(ErrorMessages.friendly("   "), "Неизвестная ошибка yt-dlp.")
    }
}
