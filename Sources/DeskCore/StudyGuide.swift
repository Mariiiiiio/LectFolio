import Foundation

/// The study guide a final review produces. Concepts are in teaching order, and each may only build on concepts before it.
public struct StudyGuide: Codable, Equatable, Sendable {
    public struct Concept: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        /// The review question for the cue column, answered by this section.
        public var cue: String
        public var definition: String?
        public var explanation: String
        public var formulas: [String]
        public var examples: [String]
        /// Listener questions answered in class or by the assistant, already phrased as Q and A.
        public var questions: [String]
        /// Anything beyond what the lecture said. Always printed as 課外補充.
        public var supplement: String?
        /// IDs of earlier concepts this one builds on.
        public var buildsOn: [String]
        public var sourceIDs: [UUID]
    }

    public struct Misconception: Codable, Equatable, Sendable {
        public var mistaken: String
        public var correct: String
        public var conceptID: String
        public var sourceIDs: [UUID]
    }

    public struct Term: Codable, Equatable, Sendable {
        public var english: String
        public var chinese: String
        public var conceptID: String
    }

    public var objectives: [String]
    public var concepts: [Concept]
    public var misconceptions: [Misconception]
    public var terms: [Term]
    public var summary: String

    /// Replaces concept IDs a model left in prose with their section numbers.
    public func readable(_ text: String) -> String {
        concepts.enumerated().sorted { $0.element.id.count > $1.element.id.count }.reduce(text) { result, entry in
            result.replacingOccurrences(of: entry.element.id, with: "第 \(entry.offset + 1) 節")
        }
    }

    /// Section number of a concept, counting from 1 in teaching order.
    public func number(of id: String) -> Int? { concepts.firstIndex { $0.id == id }.map { $0 + 1 } }

    /// When the lecture first touched a concept, from its earliest cited caption.
    public func firstHeard(_ concept: Concept, in transcripts: [Transcript]) -> Double? {
        transcripts.filter { concept.sourceIDs.contains($0.id) }.map(\.start).min()
    }

    /// Parses a model reply and rejects anything a reader could be misled by.
    public static func parse(_ reply: String, transcripts: [Transcript]) throws -> StudyGuide {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") { text = text.components(separatedBy: "\n").dropFirst().dropLast().joined(separator: "\n") }
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: Data(text.utf8)) }
        catch { throw DeskError.message("學習筆記格式不完整：\(error.localizedDescription)") }
        let known = Set(transcripts.map(\.id))
        func sources(_ values: [String]?, _ place: String) throws -> [UUID] {
            let ids = (values ?? []).compactMap(UUID.init(uuidString:))
            guard !ids.isEmpty, ids.count == values?.count, Set(ids).isSubset(of: known) else {
                throw DeskError.message("「\(place)」的來源無法對應逐字稿。")
            }
            return ids
        }
        func filled(_ value: String?, _ place: String) throws -> String {
            let value = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw DeskError.message("「\(place)」缺少內容。") }
            return value
        }
        func optional(_ value: String?) -> String? {
            let value = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        func list(_ values: [String]?) -> [String] {
            (values ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        guard let rawConcepts = raw.concepts, !rawConcepts.isEmpty else { throw DeskError.message("學習筆記沒有任何概念章節。") }
        var seen: Set<String> = []
        var concepts: [Concept] = []
        for item in rawConcepts {
            let id = try filled(item.id, "概念代號")
            let title = try filled(item.title, id)
            guard seen.insert(id).inserted else { throw DeskError.message("概念「\(title)」重複出現。") }
            let buildsOn = list(item.buildsOn)
            for earlier in buildsOn where !concepts.contains(where: { $0.id == earlier }) {
                throw DeskError.message(earlier == id ? "概念「\(title)」不能承接自己。"
                                                      : "概念「\(title)」承接的「\(earlier)」不在它之前，順序不合邏輯。")
            }
            concepts.append(Concept(id: id, title: title, cue: try filled(item.cue, "\(title)的複習提問"),
                                    definition: optional(item.definition), explanation: try filled(item.explanation, title),
                                    formulas: list(item.formulas), examples: list(item.examples), questions: list(item.questions),
                                    supplement: optional(item.supplement), buildsOn: buildsOn,
                                    sourceIDs: try sources(item.sourceIDs, title)))
        }
        let objectives = list(raw.objectives)
        guard !objectives.isEmpty else { throw DeskError.message("學習筆記缺少學習目標。") }
        let misconceptions = try (raw.misconceptions ?? []).map { item -> Misconception in
            let conceptID = try filled(item.conceptID, "常見誤解所屬概念")
            guard seen.contains(conceptID) else { throw DeskError.message("常見誤解指向不存在的概念「\(conceptID)」。") }
            return Misconception(mistaken: try filled(item.mistaken, "常見誤解"), correct: try filled(item.correct, "常見誤解的正確說法"),
                                 conceptID: conceptID, sourceIDs: try sources(item.sourceIDs, "常見誤解"))
        }
        let terms = try (raw.terms ?? []).map { item -> Term in
            let conceptID = try filled(item.conceptID, "名詞所屬概念")
            guard seen.contains(conceptID) else { throw DeskError.message("名詞指向不存在的概念「\(conceptID)」。") }
            return Term(english: try filled(item.english, "名詞英文"), chinese: try filled(item.chinese, "名詞中文"), conceptID: conceptID)
        }
        return StudyGuide(objectives: objectives, concepts: concepts, misconceptions: misconceptions, terms: terms,
                          summary: try filled(raw.summary, "總結"))
    }

    private struct Raw: Decodable {
        struct RawConcept: Decodable {
            var id, title, cue, definition, explanation, supplement: String?
            var formulas, examples, questions, buildsOn, sourceIDs: [String]?
        }
        struct RawMisconception: Decodable { var mistaken, correct, conceptID: String?; var sourceIDs: [String]? }
        struct RawTerm: Decodable { var english, chinese, conceptID: String? }
        var objectives: [String]?
        var concepts: [RawConcept]?
        var misconceptions: [RawMisconception]?
        var terms: [RawTerm]?
        var summary: String?
    }
}

extension StudyGuide {
    /// The guide as Markdown for the notes pane. The PDF lays out the same parts with its own styles.
    public func markdown(in transcripts: [Transcript]) -> String {
        var lines = ["## 學習目標"] + objectives.map { "- \($0)" }
        lines += ["", "## 概念地圖"]
        for (index, concept) in concepts.enumerated() {
            let links = concept.buildsOn.compactMap { number(of: $0) }.map { "第 \($0) 節" }
            lines.append("\(index + 1). \(concept.title)" + (links.isEmpty ? "" : "（承接\(links.joined(separator: "、"))）"))
        }
        for (index, concept) in concepts.enumerated() {
            lines += ["", "## \(index + 1). \(concept.title)", "**複習提問**：\(concept.cue)"]
            let links = concept.buildsOn.compactMap { number(of: $0) }.map { "第 \($0) 節" }
            if !links.isEmpty { lines.append("承接\(links.joined(separator: "、"))") }
            if let definition = concept.definition { lines.append("**定義**：\(definition)") }
            lines.append(concept.explanation)
            lines += concept.formulas.map { "\\[\($0)\\]" }
            lines += concept.examples.map { "**例子**：\($0)" }
            lines += concept.questions.map { "- \($0)" }
            if let supplement = concept.supplement { lines.append("課外補充：\(supplement)") }
            if let time = firstHeard(concept, in: transcripts) { lines.append("首次出現 \(timestamp(time))") }
        }
        if !misconceptions.isEmpty {
            lines += ["", "## 常見誤解"]
            for item in misconceptions {
                lines.append("- ✗ \(item.mistaken)\n  ✓ \(item.correct)（第 \(number(of: item.conceptID) ?? 0) 節）")
            }
        }
        if !terms.isEmpty {
            lines += ["", "## 重要名詞"] + terms.map { "- \($0.english)｜\($0.chinese)（第 \(number(of: $0.conceptID) ?? 0) 節）" }
        }
        lines += ["", "## 總結", summary]
        return readable(lines.joined(separator: "\n"))
    }
}
