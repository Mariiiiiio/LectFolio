import Foundation

/// A question the listener typed to the AI during class, and what came back.
public struct Question: Codable, Identifiable, Equatable, Sendable {
    public enum Reply: Codable, Equatable, Sendable {
        case waiting
        case answered(Answer)
        case failed(String)
    }

    public var id = UUID()
    public var text: String
    /// Session time, in seconds, when the question was asked.
    public var askedAt: Double
    public var provider: TextProvider
    public var reply: Reply = .waiting

    public init(text: String, askedAt: Double, provider: TextProvider) {
        self.text = text; self.askedAt = askedAt; self.provider = provider
    }
}

public struct Answer: Codable, Equatable, Sendable {
    /// What the lecture itself said, backed by `sourceIDs`.
    public var lecture: String
    public var sourceIDs: [UUID]
    /// Anything the model added beyond the lecture. Always shown under「課外補充」.
    public var supplement: String

    public init(lecture: String, sourceIDs: [UUID], supplement: String) {
        self.lecture = lecture; self.sourceIDs = sourceIDs; self.supplement = supplement
    }

    /// Parses a model reply. Lecture claims must cite rows the model was shown.
    public static func parse(_ reply: String, shown: Set<UUID>) throws -> Answer {
        struct Raw: Decodable { var lecture: String?; var sourceIDs: [String]?; var supplement: String? }
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") { text = text.components(separatedBy: "\n").dropFirst().dropLast().joined(separator: "\n") }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(text.utf8)) else {
            throw DeskError.message("回答格式無法辨識，請再問一次。")
        }
        let lecture = (raw.lecture ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let supplement = (raw.supplement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = (raw.sourceIDs ?? []).compactMap(UUID.init(uuidString:))
        guard !lecture.isEmpty || !supplement.isEmpty else { throw DeskError.message("模型沒有給出回答，請再問一次。") }
        guard ids.count == (raw.sourceIDs ?? []).count, Set(ids).isSubset(of: shown), lecture.isEmpty || !ids.isEmpty else {
            throw DeskError.message("回答引用的課堂內容無法對應逐字稿，已捨棄，請再問一次。")
        }
        return Answer(lecture: lecture, sourceIDs: lecture.isEmpty ? [] : ids, supplement: supplement)
    }
}

extension Session {
    public var askedQuestions: [Question] { questions ?? [] }

    /// Captions that ended within `window` seconds before `time`.
    public func recentTranscripts(before time: Double, window: Double = 180) -> [Transcript] {
        transcripts.filter { $0.end >= time - window && $0.start <= time }
    }

    public mutating func ask(_ question: Question) { questions = askedQuestions + [question] }

    public mutating func settle(_ id: UUID, _ reply: Question.Reply) {
        guard var list = questions, let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].reply = reply
        questions = list
    }

    /// A question still waiting after a restart will never get its answer.
    public mutating func abandonWaitingQuestions() {
        questions = questions?.map { question in
            var question = question
            if question.reply == .waiting { question.reply = .failed("App 關閉前尚未收到回答。") }
            return question
        }
    }
}
