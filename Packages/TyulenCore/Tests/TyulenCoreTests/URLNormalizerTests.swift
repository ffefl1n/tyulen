import XCTest
@testable import TyulenCore

final class URLNormalizerTests: XCTestCase {
    func testPlainHTTPSURL() {
        XCTAssertEqual(URLNormalizer.normalize("https://youtu.be/dQw4w9WgXcQ")?.absoluteString,
                       "https://youtu.be/dQw4w9WgXcQ")
    }

    func testAddsMissingScheme() {
        XCTAssertEqual(URLNormalizer.normalize("youtu.be/dQw4w9WgXcQ")?.absoluteString,
                       "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertEqual(URLNormalizer.normalize("  soundcloud.com/forss/flickermood  ")?.absoluteString,
                       "https://soundcloud.com/forss/flickermood")
    }

    func testUppercaseSchemeIsLowercased() {
        XCTAssertEqual(URLNormalizer.normalize("HTTPS://Example.com/Video")?.absoluteString,
                       "https://Example.com/Video")
    }

    func testExtractsURLFromSharedText() {
        let text = "Посмотри это видео: https://www.tiktok.com/@user/video/12345?is_from_webapp=1, спасибо!"
        XCTAssertEqual(URLNormalizer.normalize(text)?.absoluteString,
                       "https://www.tiktok.com/@user/video/12345?is_from_webapp=1")
    }

    func testExtractsBareLinkFromTextWithoutScheme() {
        XCTAssertEqual(URLNormalizer.normalize("Look: youtu.be/abc")?.absoluteString, "https://youtu.be/abc")
    }

    func testTrimsTrailingPunctuationAndBrackets() {
        XCTAssertEqual(URLNormalizer.normalize("(https://youtu.be/abc).")?.absoluteString, "https://youtu.be/abc")
        XCTAssertEqual(URLNormalizer.normalize("«https://youtu.be/abc»")?.absoluteString, "https://youtu.be/abc")
    }

    func testKeepsQueryParameters() {
        let url = "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"
        XCTAssertEqual(URLNormalizer.normalize(url)?.absoluteString, url)
    }

    func testRejectsNonHTTPAndGarbage() {
        XCTAssertNil(URLNormalizer.normalize(""))
        XCTAssertNil(URLNormalizer.normalize("   "))
        XCTAssertNil(URLNormalizer.normalize("hello world"))
        XCTAssertNil(URLNormalizer.normalize("ftp://example.com/file.mp4"))
        XCTAssertNil(URLNormalizer.normalize("magnet:?xt=urn:btih:abcdef"))
        XCTAssertNil(URLNormalizer.normalize("javascript:alert(1)"))
        XCTAssertNil(URLNormalizer.normalize("https://localhost/secret"))
    }
}
