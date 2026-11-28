import AppKit
import PDFKit
import XCTest
@testable import DeskCore

final class HandoutTests: XCTestCase {
    func testApprovedAliasesMatchWholePhrasesAndDoNotChain() {
        let handout = Handout(title: "Lecture", terms: [
            HandoutTerm(english: "SVM", misheard: ["S V M"]),
            HandoutTerm(english: "kernel", misheard: ["colonel"]),
            HandoutTerm(english: "kernel trick", misheard: ["colonel trick"]),
            HandoutTerm(english: "trick", misheard: ["kernel trick"]),
            HandoutTerm(english: "unsafe", misheard: ["svm"]),
            HandoutTerm(english: "decision boundary", misheard: ["shared alias"]),
            HandoutTerm(english: "margin", misheard: ["shared alias"])
        ])
        let raw = "The S V M uses a COLONEL\tTRICK, not colonels. SVM. shared alias."
        XCTAssertEqual(handout.corrector.correct(raw), "The SVM uses a kernel trick, not colonels. SVM. shared alias.")
        XCTAssertEqual(handout.corrector.correct("precolonel 子colonel colonel_name"), "precolonel 子colonel colonel_name")
    }

    func testDraftValidatesPageNumbersAndKeepsOnlyReviewedCorrections() throws {
        let source = HandoutSource(title: "Lecture", pages: [HandoutPage(number: 2, text: "Kernel trick")])
        let generated = """
        {
          "terms": [{"english":"Kernel trick","translation":"核技巧","pages":[2],"misheard":["kernel"]}],
          "keyPoints": [{"text":"Uses an implicit feature space","pages":[2]}]
        }
        """
        var draft = try JSONDecoder().decode(HandoutDraft.self, from: Data(generated.utf8))
        let handout = try draft.makeHandout(from: source)
        XCTAssertEqual(handout.terms.first?.pages, [2])
        XCTAssertEqual(handout.correct("kernel"), "kernel")
        XCTAssertTrue(handout.terminologyContext(for: "The kernel trick works.").contains("核技巧"))
        XCTAssertTrue(handout.terminologyContext(for: "A kernel trickster.").isEmpty)
        XCTAssertFalse(handout.terminologyContext.contains("Uses an implicit feature space"))
        XCTAssertTrue(handout.promptContext.contains("Uses an implicit feature space（講義第 2 頁）"))
        draft.keyPoints[0].pages = [1]
        XCTAssertThrowsError(try draft.makeHandout(from: source))
    }

    func testClassroomSampleAndEditedTermsSurviveReload() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HandoutStore(directory: directory)
        XCTAssertTrue(try store.loadAll().isEmpty)
        let sample = ClassroomTermSample(sessionID: UUID(), transcriptID: UUID(), start: 12.4,
                                         original: "A colonel defines similarity.")
        let term = HandoutTerm(english: "kernel", translation: "核函數", misheard: ["colonel"], sample: sample)
        let handout = Handout(title: "Class vocabulary", terms: [term])
        try store.save([handout])
        let restored = try XCTUnwrap(HandoutStore(directory: directory).loadAll().first)
        XCTAssertEqual(restored.terms.first?.sample, sample)
        XCTAssertEqual(restored.correct(sample.original), "A kernel defines similarity.")
    }

    func testLaterClassroomTermsStillCorrectAndReachLiveContext() {
        let previous = (0..<120).map { HandoutTerm(english: "Earlier term \($0)") }
        let kernel = HandoutTerm(english: "kernel", translation: "核函數", misheard: ["colonel"])
        let handout = Handout(title: "Class vocabulary", terms: previous + [kernel])
        let corrected = handout.correct("A colonel defines similarity.")
        XCTAssertEqual(corrected, "A kernel defines similarity.")
        XCTAssertTrue(handout.terminologyContext(for: corrected).contains("核函數"))
    }

    func testImportsSelectableAndScannedPDFWithPageProvenance() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Learning kernels.pdf")
        var session = Session()
        session.title = "Support vector machine"
        try PDFExport.write(session, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let scan = NSImage(size: CGSize(width: 900, height: 600), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            NSAttributedString(string: "Kernel trick", attributes: [
                .font: NSFont.systemFont(ofSize: 48),
                .foregroundColor: NSColor.black
            ]).draw(at: CGPoint(x: 60, y: 430))
            return true
        }
        let pixels = try XCTUnwrap(scan.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scannedPage = try XCTUnwrap(PDFPage(image: NSImage(cgImage: pixels, size: scan.size)))
        document.insert(scannedPage, at: 1)
        XCTAssertTrue(document.write(to: url))
        XCTAssertTrue((PDFDocument(url: url)?.page(at: 1)?.string ?? "").isEmpty)

        let source = try await HandoutImport.read(url)
        XCTAssertEqual(source.title, "Learning kernels")
        XCTAssertEqual(source.pages.map(\.number), [1, 2])
        XCTAssertTrue(source.pages[0].text.contains("Support vector machine"))
        XCTAssertTrue(source.pages[1].text.localizedCaseInsensitiveContains("Kernel trick"))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
}
