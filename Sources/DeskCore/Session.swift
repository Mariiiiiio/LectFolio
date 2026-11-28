import Foundation

public struct Transcript: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var english: String
    public var chinese: String?
    public var correctedEnglish: String?
    public var captionAudit: CaptionAudit?
    public var effectiveEnglish: String { correctedEnglish ?? english }
    public init(id: UUID = UUID(), start: Double, end: Double, english: String, chinese: String? = nil, correctedEnglish: String? = nil,
                captionAudit: CaptionAudit? = nil) {
        self.id = id; self.start = start; self.end = end
        self.english = english; self.chinese = chinese; self.correctedEnglish = correctedEnglish
        self.captionAudit = captionAudit
    }
}

public struct Note: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var sourceIDs: [UUID]
    public var revision: Int = 0
    public var protected: Bool = false
    public var suggestion: String?
    public var suggestionSources: [UUID]?
    public init(id: String, text: String, sourceIDs: [UUID] = []) {
        self.id = id; self.text = text; self.sourceIDs = sourceIDs
    }
}

public struct NoteUpdate: Codable, Sendable {
    public var id: String
    public var text: String
    public var sourceIDs: [UUID]
    public init(id: String, text: String, sourceIDs: [UUID]) {
        self.id = id; self.text = text; self.sourceIDs = sourceIDs
    }
}

public struct Session: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var created = Date()
    public var title = "未命名課堂筆記"
    public var elapsed: Double = 0
    public var transcripts: [Transcript] = []
    public var notes: [Note] = []
    public var summarizedCount = 0
    public var summaryRequested = false
    public var summaryTarget = 0
    public var ended = false
    public var finalReviewPending: Bool?
    public var handout: Handout?
    public var classroomVocabulary: Handout?
    /// Optional so sessions saved before questions existed still decode.
    public var questions: [Question]?
    /// The final review's study guide. Live notes, including the listener's edits, are left as they were.
    public var studyGuide: StudyGuide?

    public var courseTerms: Handout {
        let lessonTerms = handout?.terms ?? []
        func names(_ term: HandoutTerm) -> Set<String> {
            Set([term.english, term.acronym].map {
                $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            }.filter { !$0.isEmpty })
        }
        let lessonNames = Set(lessonTerms.flatMap(names))
        let reusable = (classroomVocabulary?.terms ?? []).filter { names($0).isDisjoint(with: lessonNames) }
        return Handout(title: handout?.title ?? classroomVocabulary?.title ?? "", terms: lessonTerms + reusable)
    }

    public var needsFinalReview: Bool {
        ended && finalReviewPending == true && !transcripts.isEmpty
    }

    public func nextTextTask(hasPartial: Bool, hasCaptionReview: Bool = false, eligible: (TextTask) -> Bool) -> TextTask? {
        if needsFinalReview && eligible(.finalReview) { return .finalReview }
        if summaryRequested && summarizedCount < transcripts.count && eligible(.summary) { return .summary }
        if (hasPartial || hasCaptionReview || transcripts.contains { $0.captionAudit == nil && $0.chinese == nil }) && eligible(.translation) { return .translation }
        return nil
    }

    public mutating func requestFinalReview() {
        guard ended, !transcripts.isEmpty else { return }
        finalReviewPending = true
    }

    public mutating func finishStudyGuide(_ guide: StudyGuide) throws {
        guard needsFinalReview else { throw DeskError.message("此場次沒有待處理的最終整理。") }
        studyGuide = guide
        finalReviewPending = false
        summarizedCount = transcripts.count
        summaryRequested = false
    }

    public init() {}

    public mutating func editNote(_ id: String, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].text = text
        notes[index].revision += 1
        notes[index].protected = true
    }

    public mutating func acceptSuggestion(_ id: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), let text = notes[i].suggestion else { return }
        notes[i].text = text
        notes[i].sourceIDs = notes[i].suggestionSources ?? notes[i].sourceIDs
        notes[i].revision += 1
        notes[i].suggestion = nil; notes[i].suggestionSources = nil
    }

    public mutating func merge(_ updates: [NoteUpdate], snapshot: [String: Int], through count: Int) throws {
        let allowed = Set(transcripts.prefix(count).map(\.id))
        guard count >= summarizedCount, count <= transcripts.count,
              !updates.isEmpty, Set(updates.map(\.id)).count == updates.count,
              updates.allSatisfy({ !$0.id.isEmpty && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.sourceIDs.isEmpty && Set($0.sourceIDs).isSubset(of: allowed) })
        else { throw DeskError.message("筆記來源驗證失敗，已保留原筆記，請重試。") }
        for update in updates {
            if let i = notes.firstIndex(where: { $0.id == update.id }) {
                if notes[i].protected || snapshot[update.id] != notes[i].revision {
                    if notes[i].text != update.text {
                        notes[i].suggestion = update.text
                        notes[i].suggestionSources = update.sourceIDs
                    }
                } else {
                    notes[i].text = update.text; notes[i].sourceIDs = update.sourceIDs
                }
            } else {
                notes.append(Note(id: update.id, text: update.text, sourceIDs: update.sourceIDs))
            }
        }
        summarizedCount = count
        summaryRequested = count < summaryTarget
    }

    public var pendingTranslations: Int { transcripts.filter { $0.chinese == nil }.count }
}

public enum DeskError: LocalizedError {
    case message(String)
    public var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}

public func timestamp(_ seconds: Double) -> String {
    let value = max(0, Int(seconds.isFinite ? seconds : 0))
    return String(format: "%02d:%02d", value / 60, value % 60)
}

public struct SessionStore {
    public let directory: URL
    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    public func save(_ session: Session) throws {
        let data = try JSONEncoder().encode(session)
        let url = directory.appendingPathComponent(session.id.uuidString + ".json")
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public func loadAll() throws -> [Session] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(Session.self, from: Data(contentsOf: $0)) }
            .sorted { $0.created > $1.created }
    }
}

public func handoutPageLabel(_ pages: [Int]) -> String {
    let values = Set(pages.filter { $0 > 0 }).sorted()
    guard !values.isEmpty else { return "講義頁碼未標註" }
    return "講義第 " + values.map(String.init).joined(separator: "、") + " 頁"
}
