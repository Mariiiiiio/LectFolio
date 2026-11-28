import DeskCore
@testable import ListeningDesk
import XCTest

final class CaptionPrototypeTests: XCTestCase {
    @MainActor
    func testLocalCaptionsContinueDuringFailedSummary() async throws {
        let model = try makeModel()
        model.replayProvider = { task, _, input in
            if task == .translation {
                let rows = try JSONDecoder().decode([[String: String]].self, from: Data(input.utf8))
                let id = try XCTUnwrap(rows.first?["id"])
                return #"{"translations":[{"id":"\#(id)","chinese":"校訂譯文","reason":""}]}"#
            }
            XCTAssertEqual(task, .summary)
            try await Task.sleep(for: .seconds(2))
            throw URLError(.notConnectedToInternet)
        }
        await model.checkCaptionAssets()
        model.receive("Warm up the room.", start: 0, end: 1, final: true)
        model.requestSummary()
        XCTAssertTrue(model.processing)
        model.receive("We measure the", start: 2, end: 3, final: false)
        model.receive("We measure the cash cycle", start: 2, end: 4, final: false)
        try await wait { !model.partialTranslation.isEmpty }
        XCTAssertTrue(model.processing)
        model.receive("We measure the cash cycle.", start: 2, end: 4, final: true)
        try await wait { model.session.transcripts.last?.captionAudit?.localFinal != nil }
        XCTAssertTrue(model.processing)
        let row = try XCTUnwrap(model.session.transcripts.last)
        XCTAssertEqual(row.english, "We measure the cash cycle.")
        XCTAssertEqual(row.start, 2)
        XCTAssertEqual(row.end, 4)
        XCTAssertEqual(row.captionAudit?.drafts.first?.english, "We measure the")
        try await wait { model.error != nil }
        XCTAssertEqual(model.session.transcripts.last?.chinese, row.chinese)
        await model.shutdown()
    }

    @MainActor
    func testLateAgentResponseCannotOverwriteManualCaption() async throws {
        let model = try makeModel()
        var received = false
        model.replayProvider = { task, instructions, input in
            XCTAssertEqual(task, .translation)
            XCTAssertEqual(instructions, CaptionPrompts.review)
            let rows = try JSONDecoder().decode([[String: String]].self, from: Data(input.utf8))
            XCTAssertEqual(rows.first?["english"], "Use 5 mg, not 50 mg.")
            XCTAssertEqual(rows.first?["firstTranslation"], "測試譯文 Use 5 mg, not 50 mg.")
            let id = try XCTUnwrap(rows.first?["id"])
            received = true
            try await Task.sleep(for: .milliseconds(400))
            return """
            {"translations":[{"id":"\(id)","chinese":"劑量是 5 毫克，並非 50 毫克。","reason":"將 mg 寫成毫克"}]}
            """
        }
        await model.checkCaptionAssets()
        model.receive("Use 5 mg, not 50 mg.", start: 0, end: 2, final: true)
        try await wait { received }
        let id = try XCTUnwrap(model.session.transcripts.first?.id)
        model.editCaption(id, chinese: "請使用 5 毫克，而非 50 毫克。")
        try await wait { !model.processing }
        let row = try XCTUnwrap(model.session.transcripts.first)
        XCTAssertEqual(row.chinese, "請使用 5 毫克，而非 50 毫克。")
        XCTAssertEqual(row.captionAudit?.manualEdits, ["請使用 5 毫克，而非 50 毫克。"])
        XCTAssertEqual(row.captionAudit?.localFinal?.english, row.english)
        XCTAssertNil(row.captionAudit?.review)
        await model.shutdown()
    }

    @MainActor
    func testReviewPersistsBesideLocalTranslationWithGlossary() async throws {
        let model = try makeModel { _ in "營運週期是 15 天。" }
        model.applyHandout(Handout(title: "Finance", terms: [
            HandoutTerm(english: "cash conversion cycle", translation: "現金轉換週期")
        ]))
        model.replayProvider = { _, _, input in
            let context = try JSONDecoder().decode([String: String].self, from: Data(input.utf8))
            XCTAssertTrue(context["courseGlossary"]?.contains("現金轉換週期") == true)
            let source = try XCTUnwrap(context["source"])
            let rows = try JSONDecoder().decode([[String: String]].self, from: Data(source.utf8))
            let id = try XCTUnwrap(rows.first?["id"])
            return """
            {"translations":[{"id":"\(id)","chinese":"現金轉換週期是 15 天，並非 50 天。","reason":"統一術語並補回否定句"}]}
            """
        }
        await model.checkCaptionAssets()
        model.receive("The cash conversion cycle is 15 days, not 50 days.", start: 0.8, end: 4.2, final: true)
        try await wait { model.session.transcripts.first?.captionAudit?.review != nil }
        let row = try XCTUnwrap(model.session.transcripts.first)
        XCTAssertEqual(row.chinese, "營運週期是 15 天。")
        XCTAssertEqual(row.captionAudit?.review?.chinese, "現金轉換週期是 15 天，並非 50 天。")
        XCTAssertEqual(row.captionAudit?.review?.reason, "統一術語並補回否定句")
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(model.session))
        XCTAssertEqual(restored.transcripts.first, row)
        await model.shutdown()
    }

    @MainActor
    func testFinalizingEarlierEnglishDoesNotEraseNextPartial() async throws {
        let model = try makeModel()
        await model.checkCaptionAssets()
        model.receive("Here is the next idea", start: 5, end: 7, final: false)
        model.receive("Previous sentence.", start: 0, end: 4, final: true)
        XCTAssertEqual(model.partial, "Here is the next idea")
        try await wait { model.partialTranslation == "測試譯文 Here is the next" }
        XCTAssertEqual(model.session.transcripts.first?.english, "Previous sentence.")
        await model.shutdown()
    }

    func testOlderCaptionPayloadHasNoAuditAndStillSchedulesTranslation() throws {
        let old = """
        {"id":"61AFA217-34D8-416C-B227-44E455CE98F2","start":0,"end":1,"english":"Hello."}
        """
        let row = try JSONDecoder().decode(Transcript.self, from: Data(old.utf8))
        var session = Session()
        session.transcripts = [row]
        XCTAssertNil(row.captionAudit)
        XCTAssertEqual(session.nextTextTask(hasPartial: false, eligible: { _ in true }), .translation)
    }

    @MainActor
    func testFinalReviewFoldsAnswersIntoNotesAndKeepsEditedSections() async throws {
        let model = try makeModel()
        model.isReplayingCaptions = true
        model.session.transcripts = [Transcript(start: 0, end: 5, english: "The cash conversion cycle is 15 days.", chinese: "現金轉換週期是 15 天。")]
        let row = model.session.transcripts[0].id
        model.session.notes = [Note(id: "overview", text: "## 整場摘要\n舊摘要", sourceIDs: [row]),
                               Note(id: "cycle", text: "## 現金轉換週期\n15 天", sourceIDs: [row])]
        model.session.summarizedCount = 1
        model.edit(model.session.notes[0], text: "## 整場摘要\n我自己寫的摘要")
        model.replayProvider = { task, _, input in
            XCTAssertEqual(task, .question)
            let id = try XCTUnwrap(input.range(of: row.uuidString)).isEmpty ? "" : row.uuidString
            return #"{"lecture":"老師說是 15 天。","sourceIDs":["\#(id)"],"supplement":"一般會與存貨週轉天數一起看。"}"#
        }
        model.ask("週期是幾天？")
        try await wait { model.asking.isEmpty }
        var sawQuestions = false
        model.replayProvider = { task, instructions, input in
            XCTAssertEqual(task, .finalReview)
            XCTAssertEqual(instructions, DeskModel.studyGuideInstructions)
            sawQuestions = input.contains("週期是幾天？") && input.contains("一般會與存貨週轉天數一起看。")
                && input.contains("我自己寫的摘要") && input.contains("editedByListener")
            return #"{"objectives":["說明週期"],"concepts":[{"id":"cycle","title":"現金轉換週期","cue":"週期幾天？","explanation":"- 15 天。","questions":["**提問**：週期是幾天？ **解答**：15 天。"],"supplement":"一般會與存貨週轉天數一起看。","buildsOn":[],"sourceIDs":["\#(row.uuidString)"]}],"misconceptions":[],"terms":[],"summary":"週期是 15 天。"}"#

        }
        await model.end()
        try await wait { !model.session.needsFinalReview && !model.processing }
        XCTAssertTrue(sawQuestions, "final review received the answered question")
        let guide = try XCTUnwrap(model.session.studyGuide)
        XCTAssertEqual(guide.concepts.first?.questions, ["**提問**：週期是幾天？ **解答**：15 天。"])
        XCTAssertEqual(guide.concepts.first?.supplement, "一般會與存貨週轉天數一起看。")
        let notes = Dictionary(uniqueKeysWithValues: model.session.notes.map { ($0.id, $0) })
        XCTAssertEqual(notes["overview"]?.text, "## 整場摘要\n我自己寫的摘要")
        XCTAssertNil(notes["overview"]?.suggestion)
        await model.shutdown()
    }

    @MainActor
    private func makeModel(translate: @escaping (String) async throws -> String = { "測試譯文 \($0)" }) throws -> DeskModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("caption-tests-\(UUID())")
        addTeardownBlock { if FileManager.default.fileExists(atPath: home.path) { try FileManager.default.removeItem(at: home) } }
        let translator = LocalCaptionTranslator(substitute: translate)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "local.ListeningDesk.CaptionTests.\(UUID())"))
        let model = DeskModel(supportDirectory: home, defaults: defaults, captionMode: .review, localCaptions: translator)
        model.isReplayingCaptions = true
        return model
    }

    @MainActor
    private func wait(for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}
