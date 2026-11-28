import Foundation

public struct ClassroomTermSample: Codable, Hashable, Sendable {
    public let sessionID: UUID
    public let transcriptID: UUID
    public let start: Double
    public let original: String

    public init(sessionID: UUID, transcriptID: UUID, start: Double, original: String) {
        self.sessionID = sessionID
        self.transcriptID = transcriptID
        self.start = start
        self.original = original
    }
}

public struct HandoutTerm: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var english: String
    public var acronym: String
    public var translation: String
    public var usage: String
    public var pages: [Int]
    public var misheard: [String]
    public var sample: ClassroomTermSample?

    public init(id: UUID = UUID(), english: String, acronym: String = "", translation: String = "",
                usage: String = "", pages: [Int] = [], misheard: [String] = [], sample: ClassroomTermSample? = nil) {
        self.id = id
        self.english = english
        self.acronym = acronym
        self.translation = translation
        self.usage = usage
        self.pages = pages
        self.misheard = misheard
        self.sample = sample
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            english: try values.decode(String.self, forKey: .english),
            acronym: try values.decodeIfPresent(String.self, forKey: .acronym) ?? "",
            translation: try values.decodeIfPresent(String.self, forKey: .translation) ?? "",
            usage: try values.decodeIfPresent(String.self, forKey: .usage) ?? "",
            pages: try values.decodeIfPresent([Int].self, forKey: .pages) ?? [],
            misheard: try values.decodeIfPresent([String].self, forKey: .misheard) ?? [],
            sample: try values.decodeIfPresent(ClassroomTermSample.self, forKey: .sample)
        )
    }
}

public struct HandoutPoint: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public var pages: [Int]

    public init(id: UUID = UUID(), text: String, pages: [Int] = []) {
        self.id = id
        self.text = text
        self.pages = pages
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            text: try values.decode(String.self, forKey: .text),
            pages: try values.decodeIfPresent([Int].self, forKey: .pages) ?? []
        )
    }
}

public struct Handout: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var terms: [HandoutTerm]
    public var keyPoints: [HandoutPoint]
    public var source: HandoutSource?

    public init(id: UUID = UUID(), title: String, terms: [HandoutTerm] = [], keyPoints: [HandoutPoint] = [], source: HandoutSource? = nil) {
        self.id = id
        self.title = title
        self.terms = terms
        self.keyPoints = keyPoints
        self.source = source
    }

    public var corrector: HandoutCorrector { HandoutCorrector(terms: terms) }

    public func correct(_ english: String) -> String { corrector.correct(english) }

    public var terminologyContext: String { terminologyContext(for: nil) }

    public func terminologyContext(for english: String?) -> String {
        let source = english.map(HandoutCorrector.normalize)
        let lines = terms.compactMap { term -> String? in
            let canonical = term.english.trimmed
            guard !canonical.isEmpty else { return nil }
            let acronym = term.acronym.trimmed
            if let source, ![canonical, acronym].contains(where: { phrase in
                guard !phrase.isEmpty else { return false }
                let literal = NSRegularExpression.escapedPattern(for: HandoutCorrector.normalize(phrase))
                return source.range(of: HandoutCorrector.wholePhrase(literal), options: .regularExpression) != nil
            }) {
                return nil
            }
            let label = acronym.isEmpty ? canonical : "\(canonical) (\(acronym))"
            let translation = term.translation.trimmed
            let usage = term.usage.trimmed
            let meaning = translation.isEmpty ? "" : " → \(translation)"
            let example = usage.isEmpty ? "" : "；用法 \(usage)"
            return "\(label)\(meaning)\(example)\(Self.pageSuffix(term.pages))"
        }
        let entries = Self.bounded(lines, maxBytes: 6000)
        guard !entries.isEmpty else { return "" }
        return "講義詞彙（\(title.trimmed.prefix(150))）\n" + entries
    }

    public var promptContext: String {
        let lines = keyPoints.prefix(HandoutDraft.maximumKeyPoints).compactMap { point -> String? in
            guard !point.text.trimmed.isEmpty else { return nil }
            return "\(point.text.trimmed)\(Self.pageSuffix(point.pages))"
        }
        let pointContext = lines.isEmpty ? "" : "講義重點（\(title.trimmed.prefix(150))，補充資料）\n" + Self.bounded(lines, maxBytes: 3500)
        return [terminologyContext, pointContext].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func pageSuffix(_ pages: [Int]) -> String {
        let positive = Set(pages.filter { $0 > 0 }).sorted()
        return positive.isEmpty ? "" : "（講義第 " + positive.map(String.init).joined(separator: "、") + " 頁）"
    }

    private static func bounded(_ lines: [String], maxBytes: Int) -> String {
        var remaining = maxBytes
        return lines.compactMap { line in
            let cost = line.utf8.count + 1
            guard cost <= remaining else { return nil }
            remaining -= cost
            return line
        }.joined(separator: "\n")
    }
}

public struct HandoutCorrector: Sendable {
    private let pattern: NSRegularExpression?
    private let replacements: [String: String]

    fileprivate init(terms: [HandoutTerm]) {
        let canonical = Set(terms.flatMap { [Self.normalize($0.english), Self.normalize($0.acronym)] })
        var candidates: [String: Set<String>] = [:]
        for term in terms {
            let english = term.english.trimmed
            guard !english.isEmpty else { continue }
            for value in term.misheard {
                let alias = Self.normalize(value)
                guard (2...120).contains(alias.count), alias.unicodeScalars.contains(where: CharacterSet.letters.contains),
                      !canonical.contains(alias) else { continue }
                candidates[alias, default: []].insert(english)
            }
        }
        replacements = candidates.compactMapValues { $0.count == 1 ? $0.first : nil }
        let alternatives = replacements.keys.sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }.map { phrase in
            phrase.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"[\p{Zs}\t]+"#)
        }
        pattern = alternatives.isEmpty ? nil : try? NSRegularExpression(
            pattern: Self.wholePhrase("(?:" + alternatives.joined(separator: "|") + ")"),
            options: .caseInsensitive
        )
    }

    public func correct(_ text: String) -> String {
        guard let pattern, !text.isEmpty else { return text }
        let original = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: original.length))
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let alias = Self.normalize(original.substring(with: match.range))
            if let replacement = replacements[alias] {
                result.replaceCharacters(in: match.range, with: replacement)
            }
        }
        return result as String
    }

    fileprivate static func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    fileprivate static func wholePhrase(_ pattern: String) -> String {
        #"(?<![\p{L}\p{M}\p{N}_])"# + pattern + #"(?![\p{L}\p{M}\p{N}_])"#
    }
}

public struct HandoutPage: Codable, Hashable, Sendable {
    public let number: Int
    public let text: String

    public init(number: Int, text: String) {
        self.number = number
        self.text = text
    }
}

public struct HandoutSource: Codable, Hashable, Sendable {
    public let title: String
    public let pages: [HandoutPage]

    public init(title: String, pages: [HandoutPage]) {
        self.title = title
        self.pages = pages
    }

    public var modelInput: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

public struct HandoutDraft: Codable, Sendable {
    public static let maximumTerms = 80
    public static let maximumKeyPoints = 25

    public var terms: [HandoutTerm]
    public var keyPoints: [HandoutPoint]

    public init(terms: [HandoutTerm] = [], keyPoints: [HandoutPoint] = []) {
        self.terms = terms
        self.keyPoints = keyPoints
    }

    public func makeHandout(from source: HandoutSource) throws -> Handout {
        guard !terms.isEmpty || !keyPoints.isEmpty else {
            throw DeskError.message("整理結果沒有詞彙或重點。")
        }
        guard terms.count <= Self.maximumTerms, keyPoints.count <= Self.maximumKeyPoints else {
            throw DeskError.message("整理結果過長，請縮短講義範圍後重試。")
        }
        let availablePages = Set(source.pages.map(\.number))
        func citedPages(_ pages: [Int]) throws -> [Int] {
            guard !pages.isEmpty, Set(pages).isSubset(of: availablePages) else {
                throw DeskError.message("整理結果的來源頁碼不符，請重試。")
            }
            return Set(pages).sorted()
        }

        let reviewedTerms = try terms.map { term in
            let english = term.english.trimmed
            let acronym = term.acronym.trimmed
            let translation = term.translation.trimmed
            let usage = term.usage.trimmed
            guard (1...120).contains(english.count), acronym.count <= 40, translation.count <= 120, usage.count <= 300 else {
                throw DeskError.message("整理結果的詞彙欄位過長或缺少英文術語。")
            }
            return HandoutTerm(english: english, acronym: acronym, translation: translation, usage: usage,
                               pages: try citedPages(term.pages))
        }
        let reviewedPoints = try keyPoints.map { point in
            let text = point.text.trimmed
            guard (1...450).contains(text.count) else {
                throw DeskError.message("整理結果的重點為空白或過長。")
            }
            return HandoutPoint(text: text, pages: try citedPages(point.pages))
        }
        return Handout(title: source.title, terms: reviewedTerms, keyPoints: reviewedPoints)
    }
}

public struct HandoutStore {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("Handouts.json") }

    public init(directory: URL) { self.directory = directory }

    public func loadAll() throws -> [Handout] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Handout].self, from: Data(contentsOf: file))
    }

    public func save(_ handouts: [Handout]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(handouts).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
