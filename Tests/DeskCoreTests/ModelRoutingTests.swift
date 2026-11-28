import XCTest
@testable import DeskCore

final class ModelRoutingTests: XCTestCase {
    func testLegacyRoutesAndIndependentProviderDefaults() throws {
        var routes = try JSONDecoder().decode(ModelRouting.self, from: Data(#"{"translation":"custom-gpt","summary":"gpt-6.1-sol","finalReview":"gpt-6.1-sol"}"#.utf8))
        XCTAssertEqual(routes.provider(for: .translation), .gpt)
        routes.select(.claude, for: .summary)
        routes.select(.gemini, for: .finalReview)
        let restored = try JSONDecoder().decode(ModelRouting.self, from: JSONEncoder().encode(routes))
        XCTAssertEqual(restored.translation, "custom-gpt")
        XCTAssertEqual(restored.provider(for: .summary), .claude)
        XCTAssertEqual(restored.summary, "claude-sonnet-5-5")
        XCTAssertEqual(restored.provider(for: .finalReview), .gemini)
        XCTAssertEqual(restored.finalReview, "gemini-3.8-flash")
    }
}
