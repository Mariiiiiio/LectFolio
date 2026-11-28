import XCTest
@testable import DeskCore

final class ProviderAPITests: XCTestCase {
    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testClaudeRequestSendsKeyInHeaderAndSourceAsUserMessage() throws {
        let request = try ProviderAPI.inference(.claude, key: "sk-test", model: "claude-sonnet-5-5",
                                                instructions: "Translate.", input: "Hello", timeout: 120)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.timeoutInterval, 120)
        let body = try json(request)
        XCTAssertEqual(body["model"] as? String, "claude-sonnet-5-5")
        XCTAssertEqual(body["system"] as? String, "Translate.")
        XCTAssertEqual(body["max_tokens"] as? Int, 16000)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        XCTAssertEqual(messages[0]["content"] as? String, "Hello")
        XCTAssertFalse(request.url!.absoluteString.contains("sk-test"))
    }

    func testGeminiRequestKeepsKeyOutOfURLAndRejectsUnsafeModelIDs() throws {
        let request = try ProviderAPI.inference(.gemini, key: "AIza-test", model: "gemini-3.8-flash",
                                                instructions: "Translate.", input: "Hello", timeout: 120)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "AIza-test")
        let body = try json(request)
        let system = try XCTUnwrap((body["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])
        XCTAssertEqual(system.first?["text"] as? String, "Translate.")
        let contents = try XCTUnwrap(body["contents"] as? [[String: Any]])
        XCTAssertEqual(contents.first?["role"] as? String, "user")
        XCTAssertEqual((contents.first?["parts"] as? [[String: Any]])?.first?["text"] as? String, "Hello")
        for bad in ["../models/x", "gemini x", "gemini-3?key=1", ""] {
            XCTAssertThrowsError(try ProviderAPI.inference(.gemini, key: "k", model: bad, instructions: "", input: "", timeout: 1))
        }
    }

    func testClaudeReplyJoinsTextBlocksSkipsThinkingAndCountsCachedInput() throws {
        let data = Data(#"""
        {"content":[{"type":"thinking","thinking":""},{"type":"text","text":"你好"},{"type":"text","text":"世界"}],
         "stop_reason":"end_turn",
         "usage":{"input_tokens":10,"output_tokens":7,"cache_read_input_tokens":3,"cache_creation_input_tokens":2}}
        """#.utf8)
        let reply = try ProviderAPI.reply(.claude, data: data, status: 200)
        XCTAssertEqual(reply.text, "你好世界")
        XCTAssertEqual(reply.usage, TokenUsage(input: 15, output: 7))
    }

    func testGeminiReplySkipsThoughtPartsAndCountsThinkingAsOutput() throws {
        let data = Data(#"""
        {"candidates":[{"content":{"role":"model","parts":[{"text":"plan","thought":true},{"text":"你好"}]},"finishReason":"STOP"}],
         "usageMetadata":{"promptTokenCount":20,"candidatesTokenCount":5,"thoughtsTokenCount":4,"totalTokenCount":29}}
        """#.utf8)
        let reply = try ProviderAPI.reply(.gemini, data: data, status: 200)
        XCTAssertEqual(reply.text, "你好")
        XCTAssertEqual(reply.usage, TokenUsage(input: 20, output: 9, total: 29))
    }

    func testTruncatedRefusedBlockedOrEmptyRepliesAreErrors() {
        let cases: [(TextProvider, String)] = [
            (.claude, #"{"content":[{"type":"text","text":"half"}],"stop_reason":"max_tokens"}"#),
            (.claude, #"{"content":[],"stop_reason":"refusal"}"#),
            (.claude, #"{"content":[{"type":"text","text":"  "}],"stop_reason":"end_turn"}"#),
            (.gemini, #"{"candidates":[{"content":{"parts":[{"text":"half"}]},"finishReason":"MAX_TOKENS"}]}"#),
            (.gemini, #"{"candidates":[{"finishReason":"SAFETY"}]}"#),
            (.gemini, #"{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}"#)
        ]
        for (provider, body) in cases {
            XCTAssertThrowsError(try ProviderAPI.reply(provider, data: Data(body.utf8), status: 200), body)
        }
    }

    func testHTTPFailuresMapToKeyModelAndRateLimitErrors() {
        func error(_ provider: TextProvider, _ status: Int, _ body: String) -> Error? {
            do { _ = try ProviderAPI.reply(provider, data: Data(body.utf8), status: status); return nil } catch { return error }
        }
        XCTAssertTrue(error(.claude, 401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#) is ProviderKeyRejected)
        XCTAssertTrue(error(.gemini, 400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}"#) is ProviderKeyRejected)
        XCTAssertTrue(error(.gemini, 403, #"{"error":{"code":403,"message":"Permission denied","status":"PERMISSION_DENIED"}}"#) is ProviderKeyRejected)
        XCTAssertTrue(error(.claude, 404, #"{"type":"error","error":{"type":"not_found_error","message":"model: claude-x"}}"#) is ModelRejected)
        XCTAssertTrue(error(.gemini, 404, #"{"error":{"code":404,"message":"models/gemini-x is not found","status":"NOT_FOUND"}}"#) is ModelRejected)
        let limited = error(.gemini, 429, #"{"error":{"code":429,"message":"Resource exhausted","status":"RESOURCE_EXHAUSTED"}}"#)
        XCTAssertTrue(limited?.localizedDescription.contains("額度或請求頻率") == true)
        let other = error(.claude, 500, "not json")
        XCTAssertTrue(other?.localizedDescription.contains("HTTP 500") == true)
    }

    func testModelListsKeepOnlyTextModelsWithStrippedIDs() throws {
        let claude = try ProviderAPI.models(.claude, data: Data(#"""
        {"data":[{"id":"claude-sonnet-5-5","display_name":"Claude Sonnet 5.5"},{"id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5"}]}
        """#.utf8), status: 200)
        XCTAssertEqual(claude, [ModelOption(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
                                ModelOption(id: "claude-haiku-5-5", name: "Claude Haiku 5.5")])
        let gemini = try ProviderAPI.models(.gemini, data: Data(#"""
        {"models":[{"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash","supportedGenerationMethods":["generateContent","countTokens"]},
                   {"name":"models/text-embedding-5","displayName":"Embedding","supportedGenerationMethods":["embedContent"]},
                   {"name":"models/gemini-live","displayName":"Live","supportedGenerationMethods":["bidiGenerateContent"]}]}
        """#.utf8), status: 200)
        XCTAssertEqual(gemini, [ModelOption(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash")])
        XCTAssertThrowsError(try ProviderAPI.models(.claude, data: Data(#"{"type":"error","error":{"type":"authentication_error","message":"x"}}"#.utf8), status: 401)) {
            XCTAssertTrue($0 is ProviderKeyRejected)
        }
    }

    func testSelectionIssueBlocksOtherProvidersAndUnavailableModels() {
        let catalog = ModelCatalog.ready([ModelOption(id: "claude-old", name: "Old", available: false)])
        XCTAssertNotNil(catalog.selectionIssue(for: "gemini-3.8-flash", provider: .claude))
        XCTAssertNotNil(catalog.selectionIssue(for: "claude-sonnet-5-5", provider: .gemini))
        XCTAssertNotNil(catalog.selectionIssue(for: " claude-old ", provider: .claude))
        XCTAssertNil(catalog.selectionIssue(for: "claude-sonnet-5-5", provider: .claude))
        XCTAssertNil(ModelCatalog.idle.selectionIssue(for: "gemini-3.8-flash", provider: .gemini))
    }
}
