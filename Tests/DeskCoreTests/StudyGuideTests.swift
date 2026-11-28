import PDFKit
import XCTest
@testable import DeskCore

enum StudyGuideFixture {
    static func reply(source: UUID, buildsOnLater: Bool = false, objectives: [String] = ["說明現金轉換週期的組成"]) -> String {
        let id = source.uuidString
        let parts: [String: Any] = [
            "objectives": objectives,
            "concepts": [
                ["id": "days", "title": "營運天數", "cue": "三種營運天數各衡量什麼？", "definition": "存貨、應收、應付各需要幾天。",
                 "explanation": "- 存貨天數加應收天數，代表現金被占用的時間。", "formulas": [], "examples": [],
                 "questions": [], "supplement": "", "buildsOn": buildsOnLater ? ["cycle"] : [], "sourceIDs": [id]],
                ["id": "cycle", "title": "現金轉換週期", "cue": "週期如何由營運天數算出？", "definition": "",
                 "explanation": "- 由第 1 節的三種天數組合而成。", "formulas": [#"CCC = DIO + DSO - DPO"#],
                 "examples": ["應收天數由 45 天降到 30 天，週期縮短 15 天。"],
                 "questions": ["**提問**：會變 50 天嗎？ **解答**：不會，是 15 天。"], "supplement": "實務上常按季計算。",
                 "buildsOn": ["days"], "sourceIDs": [id]]
            ],
            "misconceptions": [["mistaken": "週期縮短 50 天", "correct": "週期縮短 15 天", "conceptID": "cycle", "sourceIDs": [id]]],
            "terms": [["english": "cash conversion cycle", "chinese": "現金轉換週期", "conceptID": "cycle"]],
            "summary": "先理解三種天數，再組成現金轉換週期。"
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: parts), as: UTF8.self)
    }

    static func guide(source: UUID) -> StudyGuide {
        try! StudyGuide.parse(reply(source: source), transcripts: [Transcript(id: source, start: 65, end: 70, english: "x")])
    }
}

final class StudyGuideTests: XCTestCase {
    private let row = Transcript(start: 65, end: 70, english: "Unique transcript marker about days.")

    func testAConceptMayOnlyBuildOnEarlierConcepts() {
        XCTAssertNoThrow(try StudyGuide.parse(StudyGuideFixture.reply(source: row.id), transcripts: [row]))
        XCTAssertThrowsError(try StudyGuide.parse(StudyGuideFixture.reply(source: row.id, buildsOnLater: true), transcripts: [row])) {
            XCTAssertTrue($0.localizedDescription.contains("不在它之前"))
        }
    }

    func testConceptIDsInProseBecomeSectionNumbers() throws {
        let guide = StudyGuideFixture.guide(source: row.id)
        XCTAssertEqual(guide.readable("承接 days 與 cycle"), "承接 第 1 節 與 第 2 節")
    }

    func testMissingPartsAndUnknownSourcesAreRejected() {
        XCTAssertThrowsError(try StudyGuide.parse(StudyGuideFixture.reply(source: row.id, objectives: []), transcripts: [row]))
        XCTAssertThrowsError(try StudyGuide.parse(StudyGuideFixture.reply(source: UUID()), transcripts: [row]))
        XCTAssertThrowsError(try StudyGuide.parse("not json", transcripts: [row]))
    }

    func testPDFFollowsTheTemplateAndKeepsEditedNotes() throws {
        var session = Session()
        session.title = "營運資金"
        session.transcripts = [row]
        session.notes = [Note(id: "overview", text: "## 整場摘要\n我親手補的重點", sourceIDs: [row.id])]
        session.editNote("overview", text: "## 整場摘要\n我親手補的重點")
        session.handout = Handout(title: "第三章講義", keyPoints: [HandoutPoint(text: "講義的週期圖解。", pages: [12])])
        session.studyGuide = StudyGuideFixture.guide(source: row.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try PDFExport.write(session, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let cover = try XCTUnwrap(document.page(at: 0)?.string)
        XCTAssertTrue(cover.contains("學習目標") && cover.contains("說明現金轉換週期的組成"))
        let contents = try XCTUnwrap(document.page(at: 1)?.string)
        XCTAssertTrue(contents.contains("目錄"))
        let text = try XCTUnwrap(document.string)
        for expected in ["概念地圖", "承接第 1 節", "複習提問", "定義", "例子", "課外補充", "常見誤解", "重要名詞",
                         "總結", "我親手補的重點", "講義重點", "講義第 12 頁", "01:05"] {
            XCTAssertTrue(text.contains(expected), "PDF shows \(expected)")
        }
        XCTAssertFalse(text.contains("Unique transcript marker"), "no transcript appendix")
        let pageOfCycle = (0..<document.pageCount).first { document.page(at: $0)?.string?.contains("週期如何由營運天數算出") == true }
        let listed = contents.components(separatedBy: .newlines).first { $0.contains("現金轉換週期") }
        let listedPage = listed?.split(whereSeparator: \.isWhitespace).last.flatMap { Int($0) }
        XCTAssertNotNil(pageOfCycle)
        XCTAssertEqual(listedPage, pageOfCycle.map { $0 + 1 }, "contents page number matches the section's page")
        let edited = (0..<document.pageCount).first { document.page(at: $0)?.string?.contains("我親手補的重點") == true }
        let listedEdited = contents.components(separatedBy: .newlines).first { $0.contains("我的筆記") }?
            .split(whereSeparator: \.isWhitespace).last.flatMap { Int($0) }
        XCTAssertEqual(listedEdited, edited.map { $0 + 1 })
    }
}
