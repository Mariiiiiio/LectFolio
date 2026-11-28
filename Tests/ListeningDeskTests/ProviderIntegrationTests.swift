import DeskCore
import Foundation
import XCTest
@testable import ListeningDesk

final class ProviderIntegrationTests: XCTestCase {
    @MainActor
    func testGeminiClassroomFlow() async throws {
        try await verifyClassroomFlow(.gemini)
    }

    @MainActor
    func testClaudeClassroomFlow() async throws {
        try await verifyClassroomFlow(.claude)
    }

    @MainActor
    func testWithoutChatGPTAVerifiedKeyTakesOverOnlyTheTasksLeftOnChatGPT() async throws {
        XCTAssertFalse(ChatGPT.available, "ChatGPT stays closed until OpenAI issues a client ID")
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let model = fixture.model(provider: .gpt, keys: .memory([:])) { _ in Reply.geminiModels }
        model.cloud.routing = ModelRouting()
        model.cloud.routing.select(.claude, for: .question)
        try await model.saveKey("AIza-test", for: .gemini)
        for task in [TextTask.translation, .summary, .finalReview] {
            XCTAssertEqual(model.cloud.routing.provider(for: task), .gemini, task.rawValue)
        }
        XCTAssertEqual(model.cloud.routing.provider(for: .question), .claude, "an explicit choice is kept")
        XCTAssertEqual(model.api.modelOptions(for: .gemini).map(\.id), ["gemini-3.8-flash"], "the menu lists what the key can use")
        model.resetRouting()
        XCTAssertTrue(TextTask.allCases.allSatisfy { model.cloud.routing.provider(for: $0) == .gemini },
                      "the quality defaults land on a provider that has a key")
    }

    @MainActor
    func testARejectedKeyIsNotSavedAndChangesNoTask() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let model = fixture.model(provider: .gpt, keys: .memory([:])) { _ in
            Reply.http(400, #"{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT"}}"#)
        }
        model.cloud.routing = ModelRouting()
        do {
            try await model.saveKey("random", for: .gemini)
            XCTFail("an invalid key must not be accepted")
        } catch {}
        XCTAssertFalse(model.api.hasKey.contains(.gemini))
        XCTAssertFalse(model.api.canInfer(.gemini))
        XCTAssertTrue(TextTask.allCases.allSatisfy { model.cloud.routing.provider(for: $0) == .gpt })
        XCTAssertTrue(model.api.modelOptions(for: .gemini).isEmpty, "no model is offered without a working key")
    }

    @MainActor
    func testAStoredKeyTheProviderRejectsIsDropped() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let model = fixture.model(provider: .claude, keys: .memory([.claude: "revoked"])) { _ in
            Reply.http(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
        }
        XCTAssertTrue(model.api.hasKey.contains(.claude))
        await model.api.refreshModels(.claude)
        XCTAssertFalse(model.api.hasKey.contains(.claude))
        XCTAssertTrue(model.api.status[.claude]?.contains("無效") == true)
    }

    @MainActor
    func testSwitchingSessionKeepsCancelledRequestInOriginalSession() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let probe = Probe()
        let model = fixture.model(provider: .gemini) { _ in
            await probe.start()
            try await Task.sleep(for: .seconds(2))
            return Reply.http(500, "{}")
        }
        let originalID = model.session.id
        model.launch()
        let started = await waitFor(timeout: 8) { probe.startedOnce }
        XCTAssertTrue(started)
        model.newSession()
        let newID = model.session.id
        XCTAssertNotEqual(originalID, newID)
        let reported = await waitFor(timeout: 8) { !model.usage.buckets.isEmpty }
        XCTAssertTrue(reported)
        await model.shutdown()

        let file = fixture.directory.appendingPathComponent("TokenUsage.json")
        let persisted = try JSONDecoder().decode(UsageLedger.self, from: Data(contentsOf: file))
        let first = persisted.buckets.filter { $0.sessionID == originalID }
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.task, .translation)
        XCTAssertEqual(first.first?.requests, 1)
        XCTAssertEqual(first.first?.missing, 1)
        XCTAssertFalse(persisted.buckets.contains { $0.sessionID == newID })
    }

    @MainActor
    func testTruncatedReplyRetainsPendingNotesAndDoesNotBlockNewSession() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let model = fixture.model(provider: .gemini) { _ in
            Reply.http(200, #"{"candidates":[{"content":{"parts":[{"text":"partial"}]},"finishReason":"MAX_TOKENS"}]}"#)
        }
        let transcript = model.session.transcripts
        let note = Note(id: "overview", text: "人工校訂的筆記", sourceIDs: [transcript[0].id])
        model.session.notes = [note]
        model.requestSummary()
        let failed = await waitFor(timeout: 8) { !model.processing && model.error != nil }
        XCTAssertTrue(failed)
        XCTAssertTrue(model.error?.contains("長度上限") == true)
        XCTAssertEqual(model.session.notes, [note])
        XCTAssertEqual(model.session.transcripts, transcript)
        XCTAssertEqual(model.session.summarizedCount, 0)
        XCTAssertTrue(model.session.summaryRequested)

        let originalID = model.session.id
        model.newSession()
        let newID = model.session.id
        model.session.transcripts = transcript
        model.requestSummary()
        let ranInNewSession = await waitFor(timeout: 8) {
            !model.processing && model.usage.buckets.contains { $0.sessionID == newID }
        }
        XCTAssertTrue(ranInNewSession)
        XCTAssertEqual(model.usage.buckets(in: .session(originalID)).first?.requests, 1)
        XCTAssertEqual(model.usage.buckets(in: .session(newID)).first?.requests, 1)
        await model.shutdown()
    }

    @MainActor
    private func verifyClassroomFlow(_ provider: TextProvider) async throws {
        let environment = ProcessInfo.processInfo.environment
        let enabled = environment["LISTENING_DESK_VERIFY_PROVIDERS"]?.split(separator: ",") ?? []
        try XCTSkipUnless(enabled.contains(Substring(provider.rawValue)), "Opt in only with a billed API key.")
        let key = environment[provider == .claude ? "ANTHROPIC_API_KEY" : "GEMINI_API_KEY"]
        try XCTSkipUnless(key != nil, "\(provider.title) API key missing")
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let model = fixture.model(provider: provider, keys: .memory([provider: key!]))
        if let chosen = environment["LISTENING_DESK_VERIFY_MODEL"] {
            for task in TextTask.allCases { model.cloud.routing[task] = chosen }
        }
        await model.connectProvider(provider, model: model.cloud.routing[.translation])
        try XCTSkipUnless(model.api.connected.contains(provider), model.api.status[provider] ?? "connection unverified")

        let sessionID = model.session.id
        let original = model.session.transcripts
        let availableIDs = Set(original.map(\.id))
        let editedText = "## 整場摘要\n課堂筆記已由使用者校訂。"
        let tasks: [TextTask] = [.translation, .summary, .finalReview]
        var finishedTasks: [TextTask] = []
        var periodicSample: Session?
        model.launch()
        for task in tasks {
            model.error = nil
            switch task {
            case .translation:
                break
            case .summary:
                model.requestSummary()
            case .question:
                break
            case .finalReview:
                periodicSample = model.session
                if let overview = model.session.notes.first(where: { $0.id == "overview" }) {
                    model.edit(overview, text: editedText)
                }
                await model.end()
            }

            let done = await waitFor(timeout: 130) {
                guard !model.processing else { return false }
                if model.error != nil { return true }
                switch task {
                case .translation: return model.session.pendingTranslations == 0
                case .summary: return model.session.summarizedCount == original.count
                case .finalReview: return !model.session.needsFinalReview
                case .question: return true
                }
            }
            let buckets = model.usage.buckets.filter { $0.sessionID == sessionID && $0.provider == provider && $0.task == task }
            let requestCount = buckets.reduce(0) { $0 + $1.requests }
            let missing = buckets.reduce(0) { $0 + $1.missing }
            let tokens = buckets.reduce(into: TokenUsage()) { $0 += $1.tokens }
            let noteIDs = Set(model.session.notes.flatMap(\.sourceIDs))
            let citedIDs = task == .translation ? Set(model.session.transcripts.filter { $0.chinese != nil }.map(\.id)) : noteIDs
            let sourceTimes = original.filter { citedIDs.contains($0.id) }.map { timestamp($0.start) }.joined(separator: ",")
            let status = model.error ?? (done ? "completed" : "verification deadline")
            let sourceOutput = task == .translation
                ? model.session.transcripts.compactMap(\.chinese).joined(separator: " ")
                : model.session.notes.flatMap { [$0.text, $0.suggestion ?? ""] }.joined(separator: " ")
            let chinese = sourceOutput.unicodeScalars.contains { (0x4e00...0x9fff).contains(Int($0.value)) }
            print("VERIFY \(provider.rawValue) \(task.rawValue) model=\(model.cloud.routing[task]) session=\(sessionID) status=\(status) chinese=\(chinese) sources=\(sourceTimes) requests=\(requestCount) missing=\(missing) input=\(tokens.input) output=\(tokens.output) total=\(tokens.total)")
            if done, model.error == nil {
                finishedTasks.append(task)
                XCTAssertTrue(chinese)
                XCTAssertEqual(requestCount, 1)
                if task != .translation {
                    XCTAssertFalse(noteIDs.isEmpty)
                    XCTAssertTrue(noteIDs.isSubset(of: availableIDs))
                }
            }
        }
        await model.shutdown()
        XCTAssertEqual(finishedTasks, tasks)
        XCTAssertEqual(model.session.transcripts.map(\.english), original.map(\.english))
        if finishedTasks.contains(.summary) {
            XCTAssertEqual(model.session.notes.first(where: { $0.id == "overview" })?.text, editedText)
        }
        if let path = environment["LISTENING_DESK_VERIFY_OUTPUT"] {
            if let periodicSample { try saveSample(periodicSample, provider: provider, stage: "periodic", directory: path) }
            try saveSample(model.session, provider: provider, stage: "final", directory: path)
        }
    }

    @MainActor
    func testQuestionAnswersWhileTranslationHoldsTheSameProvider() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let probe = Probe()
        let reply = #"{"lecture":"","sourceIDs":[],"supplement":"動能與速度平方成正比。"}"#
        let model = fixture.model(provider: .gemini) { request in
            if String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("live lecture") { return Reply.gemini(reply) }
            await probe.start()
            try await Task.sleep(for: .seconds(4))
            return Reply.http(500, "{}")
        }
        model.launch()
        let translating = await waitFor(timeout: 8) { probe.startedOnce }
        XCTAssertTrue(translating, "translation holds a Gemini request")
        model.ask("為什麼速度加倍動能變四倍？")
        let answered = await waitFor(timeout: 3) {
            if case .answered = model.session.askedQuestions.first?.reply { return true } else { return false }
        }
        XCTAssertTrue(answered, "question answered while translation is still running")
        XCTAssertTrue(model.processing, "translation had not finished when the answer arrived")
        guard case .answered(let result) = model.session.askedQuestions.first?.reply else { return XCTFail() }
        XCTAssertEqual(result.supplement, "動能與速度平方成正比。")
        XCTAssertTrue(result.lecture.isEmpty)
        await model.shutdown()
    }

    @MainActor
    func testAtMostThreeRequestsRunAtOncePerProvider() async throws {
        let fixture = try TemporaryDesk()
        defer { fixture.cleanUp() }
        let probe = Probe()
        let api = fixture.model(provider: .gemini) { _ in
            await probe.enter()
            try await Task.sleep(for: .seconds(1))
            await probe.leave()
            return Reply.gemini("ok")
        }.api
        let clock = ContinuousClock(), start = clock.now
        let replies = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<4 {
                group.addTask { @MainActor in
                    try await api.infer(provider: .gemini, model: "gemini-3.8-flash", instructions: "x", input: "y") { _ in }
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(replies, ["ok", "ok", "ok", "ok"])
        let peak = await probe.peak
        XCTAssertEqual(peak, 3, "no more than three requests overlap")
        XCTAssertGreaterThanOrEqual(start.duration(to: clock.now), .seconds(2), "the fourth request waited for a free slot")
    }

    private func saveSample(_ session: Session, provider: TextProvider, stage: String, directory: String) throws {
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(session).write(to: output.appendingPathComponent("\(provider.rawValue)-\(stage).json"), options: .atomic)
    }

    @MainActor
    private func waitFor(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !Task.isCancelled {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }
}

private struct TemporaryDesk {
    let directory: URL
    let suite: String
    let defaults: UserDefaults

    init() throws {
        let id = UUID()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ListeningDeskVerify-\(id)")
        suite = "local.ListeningDesk.Verify.\(id)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @MainActor
    func model(provider: TextProvider, keys: APIProviders.KeyStore = .memory([.claude: "test", .gemini: "test"]),
               transport: APIProviders.Transport? = nil) -> DeskModel {
        let api = APIProviders(transport: transport, keys: keys)
        let model = DeskModel(supportDirectory: directory, defaults: defaults, api: api)
        for task in TextTask.allCases { model.cloud.routing.select(provider, for: task) }
        model.session.title = "合成課堂：速度與動能"
        model.session.transcripts = [
            Transcript(start: 0, end: 8, english: "Average speed is distance divided by time. The formula is v equals d over t. Here v is average speed, d is distance, and t is elapsed time."),
            Transcript(start: 8, end: 16, english: "Kinetic energy is E sub k equals one half times mass m times speed v squared. If the mass stays fixed and speed doubles, kinetic energy quadruples."),
            Transcript(start: 16, end: 23, english: "On the board the next equation begins with the Greek letter alpha equals. The lecturer stops before giving the right-hand side.")
        ]
        model.session.elapsed = 23
        model.recording = .paused
        model.save()
        return model
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Counts overlapping fake requests across the transport's concurrent calls.
private final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var started = false, current = 0, highest = 0
    var startedOnce: Bool { lock.withLock { started } }
    var peak: Int { get async { lock.withLock { highest } } }
    func start() async { lock.withLock { started = true } }
    func enter() async { lock.withLock { current += 1; highest = max(highest, current) } }
    func leave() async { lock.withLock { current -= 1 } }
}

enum Reply {
    static func http(_ status: Int, _ body: String) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    static let geminiModels = http(200, #"{"models":[{"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash","supportedGenerationMethods":["generateContent"]}]}"#)

    static func gemini(_ text: String) -> (Data, URLResponse) {
        let body: [String: Any] = ["candidates": [["content": ["parts": [["text": text]]], "finishReason": "STOP"]]]
        return http(200, String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self))
    }
}
