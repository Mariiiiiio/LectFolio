import XCTest
@testable import DeskCore

final class InputContrastTests: XCTestCase {
    /// Half a minute of 80 ms buffers where one in three is a pause at the room's noise level.
    private func heard(speechDecibels: Double, noiseDecibels: Double, seconds: Double = 31) -> InputContrast {
        var contrast = InputContrast()
        for index in 0..<Int(seconds / 0.08) {
            let level = index % 3 == 0 ? noiseDecibels : speechDecibels
            contrast.add(meanSquare: pow(10, level / 10), seconds: 0.08)
        }
        return contrast
    }

    func testNearbySpeechReadsCloseAndDistantSpeechReadsFar() {
        XCTAssertEqual(heard(speechDecibels: -30, noiseDecibels: -60).pickup, .close)
        XCTAssertEqual(heard(speechDecibels: -45, noiseDecibels: -60).pickup, .far)
    }

    func testAQuietRoomAndAShortListenGiveNoVerdict() {
        XCTAssertNil(heard(speechDecibels: -58, noiseDecibels: -60).pickup)
        XCTAssertNil(heard(speechDecibels: -30, noiseDecibels: -60, seconds: 10).pickup)
    }

    func testTheVerdictFollowsTheLastHalfMinute() {
        var contrast = heard(speechDecibels: -45, noiseDecibels: -60)
        for index in 0..<400 {
            contrast.add(meanSquare: pow(10, (index % 3 == 0 ? -60.0 : -30.0) / 10), seconds: 0.08)
        }
        XCTAssertEqual(contrast.pickup, .close)
    }
}
