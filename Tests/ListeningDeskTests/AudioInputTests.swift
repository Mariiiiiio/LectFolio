import AVFoundation
import XCTest
@testable import ListeningDesk

final class AudioInputTests: XCTestCase {
    func testMissingExplicitInputIsRejectedInsteadOfFallingBack() throws {
        XCTAssertNil(try AudioInputs.resolve(nil))
        XCTAssertThrowsError(try AudioInputs.resolve(UUID().uuidString)) { error in
            XCTAssertTrue(error.localizedDescription.contains("找不到選取的麥克風"))
        }
    }

    func testConnectedInputCanBeSelectedOnAnAudioEngine() throws {
        let inputs = AudioInputs.available()
        guard let selected = inputs.first(where: \.isContinuity) ?? inputs.first else {
            throw XCTSkip("No Core Audio input is available on this Mac.")
        }
        let resolved = try XCTUnwrap(AudioInputs.resolve(selected.id))
        XCTAssertEqual(resolved, selected)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        try AudioInputs.configure(XCTUnwrap(node.audioUnit), for: resolved)
        let format = node.outputFormat(forBus: 0)
        XCTAssertGreaterThan(format.channelCount, 0)
        XCTAssertGreaterThan(format.sampleRate, 0)
        print("Verified selection for \(resolved.isContinuity ? "Continuity" : "local") input: \(resolved.name)")
    }
}
