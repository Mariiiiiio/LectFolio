import DeskCore
@testable import ListeningDesk
import XCTest

final class LaneTests: XCTestCase {
    @MainActor
    func testCaptionReviewFinishesWhileSummaryRuns() async throws {
        let model = try makeModel()
        var summaryRunning = false
        model.replayProvider = { task, _, input in
            if task == .summary {
                summaryRunning = true
                defer { summaryRunning = false }
                try await Task.sleep(for: .seconds(3))
                return #"{"notes":[{"id":"overview","text":"摘要","sourceIDs":["\#(Self.firstID(in: input))"]}]}"#
            }
            return #"{"translations":[{"id":"\#(Self.firstID(in: input))","chinese":"校訂譯文","reason":""}]}"#
        }
        await model.checkCaptionAssets()
        model.receive("First point.", start: 0, end: 2, final: true)
        try await wait { model.session.transcripts.first?.captionAudit?.review != nil }
        model.requestSummary()
        try await wait { summaryRunning }
        model.receive("Second point.", start: 2, end: 4, final: true)
        try await wait { model.session.transcripts.last?.captionAudit?.review != nil }
        XCTAssertTrue(summaryRunning, "the caption review finished before the summary did")
        await model.shutdown()
    }

    @MainActor
    func testFinalReviewStartsOnlyAfterTheRunningSummary() async throws {
        let model = try makeModel()
        var order: [String] = []
        model.replayProvider = { task, _, input in
            order.append("\(task.rawValue) start")
            if task != .translation { try await Task.sleep(for: .milliseconds(600)) }
            order.append("\(task.rawValue) end")
            let id = Self.firstID(in: input)
            switch task {
            case .translation: return #"{"translations":[{"id":"\#(id)","chinese":"校訂譯文","reason":""}]}"#
            case .finalReview: return #"{"objectives":["說明週期"],"concepts":[{"id":"cycle","title":"現金轉換週期","cue":"週期幾天？","explanation":"- 15 天。","questions":["**提問**：週期是幾天？ **解答**：15 天。"],"supplement":"一般會與存貨週轉天數一起看。","buildsOn":[],"sourceIDs":["\#(id)"]}],"misconceptions":[],"terms":[],"summary":"週期是 15 天。"}"#
            default: return #"{"notes":[{"id":"overview","text":"摘要","sourceIDs":["\#(id)"]}]}"#
            }
        }
        await model.checkCaptionAssets()
        model.receive("Only point.", start: 0, end: 2, final: true)
        model.requestSummary()
        try await wait { order.contains("summary start") }
        await model.end()
        try await wait { !model.session.needsFinalReview && !model.processing }
        let notes = order.filter { !$0.hasPrefix("translation") }
        XCTAssertEqual(notes, ["summary start", "summary end", "finalReview start", "finalReview end"])
        await model.shutdown()
    }

    @MainActor
    func testIncompleteStudyGuideIsRetriedWithTheProblem() async throws {
        let model = try makeModel()
        var attempts: [String] = []
        model.replayProvider = { task, _, input in
            let id = Self.firstID(in: input)
            guard task == .finalReview else { return #"{"translations":[{"id":"\#(id)","chinese":"校訂譯文","reason":""}]}"# }
            attempts.append(input)
            let objectives = attempts.count == 1 ? "[]" : #"["說明週期"]"#
            return #"{"objectives":\#(objectives),"concepts":[{"id":"cycle","title":"週期","cue":"幾天？","explanation":"- 15 天。","buildsOn":[],"sourceIDs":["\#(id)"]}],"summary":"15 天。"}"#
        }
        await model.checkCaptionAssets()
        model.receive("The cycle is 15 days.", start: 0, end: 2, final: true)
        model.session.summarizedCount = 1
        await model.end()
        try await wait { model.session.studyGuide != nil }
        XCTAssertEqual(attempts.count, 2)
        XCTAssertFalse(attempts[0].contains("problemWithPreviousAttempt"))
        XCTAssertTrue(attempts[1].contains("學習目標"), "the retry names what was missing")
        XCTAssertNil(model.error)
        await model.shutdown()
    }

    @MainActor
    func testNewSessionCancelsBothLanes() async throws {
        let model = try makeModel()
        var started: Set<TextTask> = [], cancelled: Set<TextTask> = []
        model.replayProvider = { task, _, _ in
            started.insert(task)
            do { try await Task.sleep(for: .seconds(5)) } catch { cancelled.insert(task); throw error }
            return "{}"
        }
        await model.checkCaptionAssets()
        model.receive("A point.", start: 0, end: 2, final: true)
        model.requestSummary()
        try await wait { started == [.translation, .summary] }
        model.newSession()
        try await wait { cancelled == [.translation, .summary] && !model.processing }
        await model.shutdown()
    }

    private static func firstID(in text: String) -> String {
        let pattern = try! NSRegularExpression(pattern: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}")
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return "" }
        return String(text[Range(match.range, in: text)!])
    }

    @MainActor
    private func makeModel() throws -> DeskModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lane-tests-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "local.ListeningDesk.LaneTests.\(UUID())"))
        let model = DeskModel(supportDirectory: home, defaults: defaults, captionMode: .review,
                              localCaptions: LocalCaptionTranslator(substitute: { "本機 \($0)" }))
        model.isReplayingCaptions = true
        return model
    }

    @MainActor
    private func wait(for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}
