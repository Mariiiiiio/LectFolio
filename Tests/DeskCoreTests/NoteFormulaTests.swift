import AppKit
import PDFKit
import XCTest
@testable import DeskCore

final class NoteFormulaTests: XCTestCase {
    func testFormulaDelimitersPreserveMarkdownCodeAndCurrency() {
        let source = #"估計 \(\alpha_i^2\)，另有 $x^2$。費用 $5 至 $10，保留 "# + "\u{60}" + #"\(literal\)"# + "\u{60}。"
        let formulas = NoteSource.fragments(in: source).compactMap { fragment -> String? in
            if case .formula(let value) = fragment { return value.latex }
            return nil
        }
        XCTAssertEqual(formulas, [#"\alpha_i^2"#, "x^2"])
        let displayed = NoteTextLayout.attributed(source, width: 420, surface: .preview)
        XCTAssertTrue(displayed.string.contains("$5 至 $10"))
        XCTAssertTrue(displayed.string.contains(#"\(literal\)"#))
        var attachments = 0
        displayed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: displayed.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment {
                attachments += 1
                XCTAssertNotNil(attachment.image)
                XCTAssertGreaterThan(attachment.bounds.width, 0)
            }
        }
        XCTAssertEqual(attachments, 2)
        let broken = NoteTextLayout.attributed(#"課堂 \(x+；下一行再補充。"#, width: 420, surface: .preview)
        XCTAssertTrue(broken.string.contains(#"〔公式無法顯示〕\(x+"#))
    }

    func testReviewedNotesExportFormulasSourcesAndProtectedEdits() throws {
        var session = Session()
        session.title = "合成課堂｜條件機率與更新"
        session.created = Date(timeIntervalSince1970: 1_794_480_000)
        session.elapsed = 178
        let intro = Transcript(start: 74, end: 88, english: "Let alpha sub i squared be the weight. Take the sum over i.",
                               chinese: "令 α 的下標 i 的平方作為權重，並對 i 加總。")
        let rule = Transcript(start: 146, end: 170,
                               english: "Define q as the numerator a over b, then add beta. The denominator is nonzero.",
                               chinese: "令 q 為 a 除以 b，再加上 beta。分母非零。")
        session.transcripts = [intro, rule]
        session.summarizedCount = 1
        session.notes = [Note(id: "overview", text: "## 整場摘要\n從權重開始，稍後定義 q。", sourceIDs: [intro.id])]
        let immediate = session.notes[0].text
        let manual = "## 整場摘要\n" + #"手動校訂：權重使用 \(\alpha_i^2\)，保留我的說法。"#
        session.editNote("overview", text: manual)
        session.ended = true
        session.requestFinalReview()
        let snapshot = Dictionary(uniqueKeysWithValues: session.notes.map { ($0.id, $0.revision) })
        let practice = (1...34).map { number in
            "\(number). 將權重與更新式分開書寫。先確認分母非零，再依原文核對符號與計算順序。"
        }.joined(separator: "\n")
        let updated = #"""
        ## 更新式
        講者先定義分數，再加入 \(\beta\)。第一行的分母為 \(b\)，且 \(b\neq 0\)。
        \[
        \begin{aligned}
        q_0 &= \frac{a}{b} \\
        q_1 &= q_0 + \beta
        \end{aligned}
        \]
        ### 課堂練習
        """# + "\n" + practice + "\n" + #"""
        ### 跨頁核對
        $$
        q_1 = \frac{a}{b}+\beta
        $$
        公式待核對：講者只口述下一個等式的左側。
        未辨識指令樣本：\(\unsupportedcommand{x}\)。
        """#
        try session.merge([
            NoteUpdate(id: "overview", text: "## 整場摘要\nAI 建議改寫：從權重進入更新式。", sourceIDs: [intro.id, rule.id]),
            NoteUpdate(id: "update", text: updated, sourceIDs: [rule.id]),
            NoteUpdate(id: "terms", text: "## 重要名詞\n- **Denominator**：分母。", sourceIDs: [rule.id])
        ], snapshot: snapshot, through: session.transcripts.count)
        session.handout = Handout(title: "合成講義", keyPoints: [HandoutPoint(text: "講義另附條件機率範例。", pages: [4])])
        XCTAssertEqual(immediate, "## 整場摘要\n從權重開始，稍後定義 q。")
        XCTAssertEqual(session.notes[0].text, manual)
        XCTAssertEqual(session.notes[0].suggestionSources, [intro.id, rule.id])
        XCTAssertEqual(session.notes[1].sourceIDs, [rule.id])

        let evidence = ProcessInfo.processInfo.environment["LISTENING_DESK_EVIDENCE_DIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        let directory = evidence ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { if evidence == nil { try? FileManager.default.removeItem(at: directory) } }
        let url = directory.appendingPathComponent("\(AppBrand.name) Formula Sample.pdf")
        try PDFExport.write(session, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let text = try XCTUnwrap(document.string)
        XCTAssertGreaterThanOrEqual(document.pageCount, 2)
        XCTAssertTrue(text.contains("手動校訂"))
        XCTAssertFalse(text.contains("AI 建議改寫"))
        XCTAssertTrue(text.contains("01:14"))
        XCTAssertTrue(text.contains("02:26"))
        XCTAssertTrue(text.contains("講義第 4 頁"))
        XCTAssertTrue(text.contains("跨頁核對"))
        XCTAssertTrue(text.contains("公式待核對"))
        XCTAssertTrue(text.contains("公式無法顯示"))
        XCTAssertTrue(text.contains(#"\unsupportedcommand"#))
        XCTAssertFalse(text.contains(#"\frac"#))
        XCTAssertFalse(text.contains(intro.english))
    }
}
