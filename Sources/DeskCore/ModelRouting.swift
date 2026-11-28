import Foundation

public enum TextTask: String, Codable, CaseIterable, Identifiable, Sendable {
    case translation, summary, finalReview, question
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .translation: return "即時翻譯"
        case .summary: return "定期摘要"
        case .finalReview: return "最終整理"
        case .question: return "課堂提問"
        }
    }
}

public enum TextProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case gpt, claude, gemini
    public var id: String { rawValue }
    public var title: String {
        switch self { case .gpt: return "ChatGPT"; case .claude: return "Claude"; case .gemini: return "Gemini" }
    }
    public var qualityModel: String {
        switch self {
        case .gpt: return "gpt-6.1-sol"
        case .claude: return "claude-sonnet-5-5"
        case .gemini: return "gemini-3.8-flash"
        }
    }
}

public struct ModelRouting: Codable, Equatable, Sendable {
    public static let qualityModel = "gpt-6.1-sol"
    public var translation = qualityModel
    public var summary = qualityModel
    public var finalReview = qualityModel
    /// Optional so routing saved before questions existed still decodes.
    public var question: String?
    public var providers: [String: TextProvider]?
    public init() {}
    public func provider(for task: TextTask) -> TextProvider { providers?[task.rawValue] ?? .gpt }
    public mutating func select(_ provider: TextProvider, for task: TextTask) {
        guard provider != self.provider(for: task) else { return }
        if providers == nil { providers = [:] }
        providers?[task.rawValue] = provider
        self[task] = provider.qualityModel
    }


    public subscript(task: TextTask) -> String {
        get {
            switch task {
            case .translation: return translation
            case .summary: return summary
            case .finalReview: return finalReview
            case .question: return question ?? Self.qualityModel
            }
        }
        set {
            switch task {
            case .translation: translation = newValue
            case .summary: summary = newValue
            case .finalReview: finalReview = newValue
            case .question: question = newValue
            }
        }
    }

    public func validatedModel(for task: TextTask, available: [String]) throws -> String {
        let model = self[task]
        guard available.contains(model) else {
            throw DeskError.message("\(task.title)的模型 \(model) 目前無法使用，請在設定中選擇帳號可用模型。")
        }
        return model
    }
}
