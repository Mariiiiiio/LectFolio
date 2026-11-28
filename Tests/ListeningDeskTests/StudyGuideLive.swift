import DeskCore
@testable import ListeningDesk
import XCTest

/// Runs a real final review on a saved session through the Gemini API and writes the old and new PDFs.
/// Needs STUDY_GUIDE_SESSION, STUDY_GUIDE_OUTPUT, STUDY_GUIDE_MODEL and GEMINI_API_KEY; skipped otherwise.
/// STUDY_GUIDE_REUSE redraws new.pdf from the saved guide.json without calling the model.
final class StudyGuideLive: XCTestCase {
    @MainActor
    func testRealSessionStudyGuide() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let sessionPath = environment["STUDY_GUIDE_SESSION"], let output = environment["STUDY_GUIDE_OUTPUT"],
              let key = environment["GEMINI_API_KEY"], let chosen = environment["STUDY_GUIDE_MODEL"] else { throw XCTSkip("Set the study guide variables to run.") }
        let out = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("study-guide-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "local.ListeningDesk.StudyGuideLive.\(UUID())"))
        let model = DeskModel(supportDirectory: home, defaults: defaults, api: APIProviders(keys: .memory([.gemini: key])))
        model.cloud.routing.select(.gemini, for: .finalReview)
        model.cloud.routing[.finalReview] = chosen

        var session = try JSONDecoder().decode(Session.self, from: Data(contentsOf: URL(fileURLWithPath: sessionPath)))
        session.ended = true
        session.studyGuide = nil
        session.finalReviewPending = true
        session.summarizedCount = session.transcripts.count
        session.summaryRequested = false
        try PDFExport.write(session, to: out.appendingPathComponent("old.pdf"))
        if environment["STUDY_GUIDE_REUSE"] != nil {
            session.studyGuide = try JSONDecoder().decode(StudyGuide.self, from: Data(contentsOf: out.appendingPathComponent("guide.json")))
            try PDFExport.write(session, to: out.appendingPathComponent("new.pdf"))
            return
        }
        model.session = session
        model.recording = .ended
        let clock = ContinuousClock(), start = clock.now
        model.retry()
        let deadline = clock.now.advanced(by: .seconds(420))
        while model.session.studyGuide == nil, model.error == nil, clock.now < deadline { try await Task.sleep(for: .seconds(1)) }
        let seconds = start.duration(to: clock.now).components.seconds
        print("STUDYGUIDE seconds=\(seconds) error=\(model.error ?? "none")")
        let guide = try XCTUnwrap(model.session.studyGuide, model.error ?? "no guide before the deadline")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(guide).write(to: out.appendingPathComponent("guide.json"))
        try PDFExport.write(model.session, to: out.appendingPathComponent("new.pdf"))
        await model.shutdown()
    }
}
