import Foundation

public struct ResponseStream {
    public private(set) var text = ""
    public private(set) var usage: TokenUsage?
    public private(set) var completed = false
    public init() {}
    public mutating func consume(_ json: Data) throws {
        guard let event = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let type = event["type"] as? String else { return }
        switch type {
        case "response.output_text.delta": text += event["delta"] as? String ?? ""
        case "response.completed":
            usage = TokenUsage.standard((event["response"] as? [String: Any])?["usage"] as? [String: Any])
            completed = true
        case "response.failed", "response.incomplete", "error":
            let response = event["response"] as? [String: Any]
            usage = TokenUsage.standard(response?["usage"] as? [String: Any])
            let error = response?["error"] as? [String: Any] ?? event["error"] as? [String: Any] ?? event
            throw InferenceError(code: error["code"] as? String ?? type)
        default: break
        }
    }
    public func result() throws -> String {
        guard completed, !text.isEmpty else { throw InferenceError(code: "interrupted_stream") }
        return text
    }
}

public struct InferenceError: LocalizedError {
    public let code: String
    public init(code: String) { self.code = code }
    public var requiresAction: Bool {
        code.contains("subscription") || code.contains("limit") || code.contains("eligib") ||
        code.contains("auth") || code.contains("grant") || code == "http_401" || code == "http_403" || code == "http_429"
    }
    public var errorDescription: String? {
        if code.contains("limit") || code == "http_429" { return "訂閱額度或請求頻率已達限制。英文轉錄會繼續；恢復額度後按「重試待處理」。" }
        if requiresAction { return "ChatGPT 授權或訂閱用量目前不可用（\(code)）。請重新登入或稍後重試；不會改用付費 API。" }
        return "雲端處理未完成（\(code)）。已保留待處理內容。"
    }
}
