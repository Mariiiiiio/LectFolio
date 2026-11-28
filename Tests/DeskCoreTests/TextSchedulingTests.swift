import XCTest
@testable import DeskCore

final class TextSchedulingTests: XCTestCase {
    func testFinalReviewCanFinishAnEndedSessionWithSummaryWaitingOnAnotherProvider() throws {
        var session = Session()
        let transcript = Transcript(start: 0, end: 1, english: "This is a lecture.", chinese: "這是課堂內容。")
        session.transcripts = [transcript]
        session.summaryRequested = true
        session.summaryTarget = 1
        session.ended = true
        session.requestFinalReview()

        XCTAssertEqual(session.nextTextTask(hasPartial: false) { $0 == .finalReview }, .finalReview)
        XCTAssertEqual(session.nextTextTask(hasPartial: false) { _ in true }, .finalReview)
        XCTAssertEqual(session.nextTextTask(hasPartial: false) { $0 == .summary }, .summary)

        try session.finishStudyGuide(StudyGuideFixture.guide(source: transcript.id))
        XCTAssertFalse(session.summaryRequested)
        XCTAssertFalse(session.needsFinalReview)
        XCTAssertNil(session.nextTextTask(hasPartial: false) { _ in true })
    }

    func testActiveSessionDoesNotStartFinalReview() {
        var session = Session()
        session.transcripts = [Transcript(start: 0, end: 1, english: "This is a lecture.")]
        session.summaryRequested = true
        session.summaryTarget = 1
        session.finalReviewPending = true

        XCTAssertEqual(session.nextTextTask(hasPartial: false) { _ in true }, .summary)
        XCTAssertEqual(session.nextTextTask(hasPartial: false) { $0 == .translation }, .translation)
        XCTAssertNil(session.nextTextTask(hasPartial: false) { $0 == .finalReview })
    }
}
