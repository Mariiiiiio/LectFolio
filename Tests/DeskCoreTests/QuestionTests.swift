import XCTest
@testable import DeskCore

final class QuestionTests: XCTestCase {
    func testLectureAnswersMustCiteShownCaptions() throws {
        let shown = UUID(), unseen = UUID()
        let cited = try Answer.parse(#"{"lecture":"老師說是 15 天。","sourceIDs":["\#(shown.uuidString)"],"supplement":""}"#, shown: [shown])
        XCTAssertEqual(cited.sourceIDs, [shown])
        XCTAssertThrowsError(try Answer.parse(#"{"lecture":"老師說是 15 天。","sourceIDs":["\#(unseen.uuidString)"],"supplement":""}"#, shown: [shown]))
        XCTAssertThrowsError(try Answer.parse(#"{"lecture":"老師說是 15 天。","sourceIDs":[],"supplement":""}"#, shown: [shown]))
        let outside = try Answer.parse(#"{"lecture":"","sourceIDs":[],"supplement":"一般定義如下。"}"#, shown: [shown])
        XCTAssertEqual(outside.supplement, "一般定義如下。")
        XCTAssertThrowsError(try Answer.parse("not json", shown: [shown]))
    }

    func testOldSessionsDecodeAndRestartsDoNotLeaveQuestionsWaiting() throws {
        var session = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(Session()))
        XCTAssertTrue(session.askedQuestions.isEmpty)
        let question = Question(text: "這是什麼？", askedAt: 30, provider: .gemini)
        session.ask(question)
        session = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(session.askedQuestions.first?.reply, .waiting)
        session.abandonWaitingQuestions()
        if case .failed = session.askedQuestions.first?.reply {} else { XCTFail("waiting question survives a restart") }
    }

    func testOnlyTheLastThreeMinutesAreSent() {
        var session = Session()
        session.transcripts = [Transcript(start: 0, end: 10, english: "old"), Transcript(start: 200, end: 210, english: "new")]
        XCTAssertEqual(session.recentTranscripts(before: 300).map(\.english), ["new"])
    }

    func testRoutingSavedBeforeQuestionsStillDecodes() throws {
        let old = #"{"translation":"gpt-6.1-sol","summary":"gpt-6.1-sol","finalReview":"gpt-6.1-sol"}"#
        let routing = try JSONDecoder().decode(ModelRouting.self, from: Data(old.utf8))
        XCTAssertEqual(routing[.question], ModelRouting.qualityModel)
        XCTAssertEqual(routing.provider(for: .question), .gpt)
    }
}
