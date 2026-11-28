import Foundation

public struct ProviderKeyRejected: LocalizedError {
    public let provider: TextProvider
    public init(provider: TextProvider) { self.provider = provider }
    public var errorDescription: String? {
        "\(provider.title) · API key 無效或沒有權限。請在設定中重新輸入。"
    }
}

public struct ModelRejected: LocalizedError {
    public let provider: TextProvider
    public init(provider: TextProvider) { self.provider = provider }
    public var errorDescription: String? {
        "\(provider.title) · 指定模型目前無法使用。請重新載入清單或選擇其他模型。"
    }
}

public struct ModelOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let available: Bool

    public init(id: String, name: String, available: Bool = true) {
        self.id = id
        self.name = name
        self.available = available
    }

    public func matches(_ model: String) -> Bool { id == model.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum ModelCatalog: Equatable, Sendable {
    case idle, loading, noKey, failed(String)
    case ready([ModelOption])

    public var options: [ModelOption] {
        if case .ready(let models) = self { return models }
        return []
    }

    public func selectionIssue(for model: String, provider: TextProvider) -> String? {
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.hasPrefix(provider == .claude ? "claude-" : "gemini-") {
            return "請在設定中選擇 \(provider.title) 模型。"
        }
        if options.first(where: { $0.id == id })?.available == false {
            return "此 API key 目前無法使用這個模型。請在設定中重新選擇。"
        }
        return nil
    }
}

/// Builds and reads the Claude Messages API and Gemini generateContent calls made with the user's own API key.
public enum ProviderAPI {
    static let anthropic = URL(string: "https://api.anthropic.com/v1")!
    static let gemini = URL(string: "https://generativelanguage.googleapis.com/v1beta")!
    static let anthropicVersion = "2026-10-21"
    /// Non-streaming requests stay at 16K output tokens so a whole-lecture review finishes inside one HTTP response.
    static let maxOutputTokens = 16000

    public static func inference(_ provider: TextProvider, key: String, model: String, instructions: String, input: String,
                                 timeout: TimeInterval) throws -> URLRequest {
        guard validID(model) else { throw DeskError.message("請在設定中選擇 \(provider.title) 模型。") }
        var request: URLRequest
        let body: [String: Any]
        switch provider {
        case .claude:
            request = authorized(.claude, url: anthropic.appendingPathComponent("messages"), key: key)
            body = ["model": model, "max_tokens": maxOutputTokens, "system": instructions,
                    "messages": [["role": "user", "content": input]]]
        case .gemini:
            request = authorized(.gemini, url: gemini.appendingPathComponent("models/\(model):generateContent"), key: key)
            body = ["systemInstruction": ["parts": [["text": instructions]]],
                    "contents": [["role": "user", "parts": [["text": input]]]]]
        case .gpt:
            throw DeskError.message("ChatGPT 不使用 API key。")
        }
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func modelList(_ provider: TextProvider, key: String) -> URLRequest {
        var request = provider == .claude
            ? authorized(.claude, url: URL(string: "\(anthropic)/models?limit=1000")!, key: key)
            : authorized(.gemini, url: URL(string: "\(gemini)/models?pageSize=1000")!, key: key)
        request.timeoutInterval = 15
        return request
    }

    public static func reply(_ provider: TextProvider, data: Data, status: Int) throws -> (text: String, usage: TokenUsage?) {
        let value = try success(provider, data: data, status: status)
        let text: String, usage: TokenUsage?, stop: String?
        if provider == .claude {
            let blocks = value["content"] as? [[String: Any]] ?? []
            text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            stop = value["stop_reason"] as? String
            let fields = value["usage"] as? [String: Any]
            usage = TokenUsage.standard(fields).map {
                let cached = (TokenUsage.count(fields?["cache_read_input_tokens"]) ?? 0) + (TokenUsage.count(fields?["cache_creation_input_tokens"]) ?? 0)
                return TokenUsage(input: $0.input + cached, output: $0.output)
            }
            if stop == "refusal" { throw DeskError.message("Claude · 模型拒絕回應這段內容。") }
            if ["max_tokens", "model_context_window_exceeded"].contains(stop) {
                throw DeskError.message("Claude · 已達文字長度上限，未取得完整回應。請重試。")
            }
        } else {
            if let blocked = (value["promptFeedback"] as? [String: Any])?["blockReason"] as? String {
                throw DeskError.message("Gemini · 內容被安全設定擋下（\(blocked)）。")
            }
            let candidate = (value["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
            stop = candidate?["finishReason"] as? String
            let meta = value["usageMetadata"] as? [String: Any]
            usage = TokenUsage.count(meta?["promptTokenCount"]).map { input in
                TokenUsage(input: input, output: (TokenUsage.count(meta?["candidatesTokenCount"]) ?? 0) + (TokenUsage.count(meta?["thoughtsTokenCount"]) ?? 0),
                           total: TokenUsage.count(meta?["totalTokenCount"]))
            }
            if stop == "MAX_TOKENS" { throw DeskError.message("Gemini · 已達文字長度上限，未取得完整回應。請重試。") }
            if let stop, stop != "STOP" { throw DeskError.message("Gemini · 回應被中止（\(stop)）。") }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeskError.message("\(provider.title) · 未回傳文字。請重試。")
        }
        return (text, usage)
    }

    public static func models(_ provider: TextProvider, data: Data, status: Int) throws -> [ModelOption] {
        let value = try success(provider, data: data, status: status)
        if provider == .claude {
            return (value["data"] as? [[String: Any]] ?? []).compactMap { row in
                guard let id = row["id"] as? String, validID(id) else { return nil }
                return ModelOption(id: id, name: row["display_name"] as? String ?? id)
            }
        }
        return (value["models"] as? [[String: Any]] ?? []).compactMap { row in
            guard let name = row["name"] as? String, name.hasPrefix("models/gemini-"),
                  (row["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true else { return nil }
            let id = String(name.dropFirst("models/".count))
            return validID(id) ? ModelOption(id: id, name: row["displayName"] as? String ?? id) : nil
        }
    }

    private static func authorized(_ provider: TextProvider, url: URL, key: String) -> URLRequest {
        var request = URLRequest(url: url)
        if provider == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
        return request
    }

    private static func success(_ provider: TextProvider, data: Data, status: Int) throws -> [String: Any] {
        let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (200..<300).contains(status) else {
            let message = ((value?["error"] as? [String: Any])?["message"] as? String) ?? ""
            switch status {
            case 401, 403: throw ProviderKeyRejected(provider: provider)
            case 400 where message.localizedCaseInsensitiveContains("api key"): throw ProviderKeyRejected(provider: provider)
            case 404: throw ModelRejected(provider: provider)
            case 429: throw DeskError.message("\(provider.title) · 額度或請求頻率已達限制，請稍後重試。")
            default: throw DeskError.message("\(provider.title) · 請求失敗（HTTP \(status)）\(message.isEmpty ? "" : "：" + message)")
            }
        }
        guard let value else { throw DeskError.message("\(provider.title) · 回應格式無法讀取。") }
        return value
    }

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
    }
}
