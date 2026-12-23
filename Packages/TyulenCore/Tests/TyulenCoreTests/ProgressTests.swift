import XCTest
@testable import TyulenCore

final class ProgressTests: XCTestCase {
    func testParsesFullLine() {
        let line = "__PROG__ 1048576 10485760 NA 524288.5 18"
        let progress = TrackProgress.parse(line)
        XCTAssertEqual(progress, TrackProgress(downloaded: 1_048_576, total: 10_485_760, speed: 524_288.5, eta: 18))
        XCTAssertEqual(progress?.fraction ?? 0, 0.1, accuracy: 0.0001)
    }

    func testFallsBackToEstimatedTotal() {
        let line = "__PROG__ 1000.0 NA 5000.0 NA NA"
        let progress = TrackProgress.parse(line)
        XCTAssertEqual(progress?.downloaded, 1000)
        XCTAssertEqual(progress?.total, 5000)
        XCTAssertNil(progress?.speed)
        XCTAssertNil(progress?.eta)
        XCTAssertEqual(progress?.fraction ?? 0, 0.2, accuracy: 0.0001)
    }

    func testMissingTotalGivesNoFraction() {
        let progress = TrackProgress.parse("__PROG__ 42 NA NA 1000.0 3")
        XCTAssertEqual(progress?.downloaded, 42)
        XCTAssertNil(progress?.total)
        XCTAssertNil(progress?.fraction)
        XCTAssertEqual(progress?.eta, 3)
    }

    func testZeroOrNegativeValuesAreTreatedAsUnknown() {
        let progress = TrackProgress.parse("__PROG__ 10 0 0 0 -1")
        XCTAssertEqual(progress?.downloaded, 10)
        XCTAssertNil(progress?.total)
        XCTAssertNil(progress?.speed)
        XCTAssertNil(progress?.eta)
    }

    func testFractionIsClamped() {
        let over = TrackProgress(downloaded: 2000, total: 1000, speed: nil, eta: nil)
        XCTAssertEqual(over.fraction, 1)
        let zero = TrackProgress(downloaded: 0, total: 0, speed: nil, eta: nil)
        XCTAssertNil(zero.fraction)
    }

    func testIgnoresOtherLines() {
        XCTAssertNil(TrackProgress.parse(""))
        XCTAssertNil(TrackProgress.parse("[download] Destination: media.mp4"))
        XCTAssertNil(TrackProgress.parse("__PROG__ NA NA NA NA NA"))
        XCTAssertNil(TrackProgress.parse("__PROG__ 10"))
        XCTAssertNil(TrackProgress.parse("WARNING __PROG__"))
    }

    func testParsesWithSurroundingTextOrTabs() {
        let progress = TrackProgress.parse("[download] __PROG__\t2048 4096 NA 512 4")
        XCTAssertEqual(progress, TrackProgress(downloaded: 2048, total: 4096, speed: 512, eta: 4))
    }
}
