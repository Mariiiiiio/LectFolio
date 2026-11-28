import Foundation

public struct TokenUsage: Codable, Equatable, Sendable {
    public var input: Int
    public var output: Int
    public var total: Int
    public init(input: Int = 0, output: Int = 0, total: Int? = nil) {
        self.input = input
        self.output = output
        self.total = total ?? input + output
    }

    public static func += (left: inout Self, right: Self) {
        left.input += right.input
        left.output += right.output
        left.total += right.total
    }

    static func standard(_ fields: [String: Any]?) -> Self? {
        guard let fields, let input = count(fields["input_tokens"]), let output = count(fields["output_tokens"]) else { return nil }
        return Self(input: input, output: output, total: count(fields["total_tokens"]))
    }

    static func count(_ value: Any?) -> Int? {
        guard let number = value as? Int, (0...1_000_000_000).contains(number) else { return nil }
        return number
    }
}

public struct UsageAttempt: Sendable {
    public let id: UUID
    public let sessionID: UUID?
    public let provider: TextProvider
    public let task: TextTask?
    public let startedAt: Date

    public init(sessionID: UUID?, provider: TextProvider, task: TextTask?, startedAt: Date = Date(), id: UUID = UUID()) {
        self.id = id
        self.sessionID = sessionID
        self.provider = provider
        self.task = task
        self.startedAt = startedAt
    }
}

public enum UsageScope: Hashable, Sendable {
    case all
    case session(UUID)
    case unassigned
}

public struct UsageBucket: Codable, Equatable, Sendable {
    public let hour: Date
    public let sessionID: UUID?
    public let provider: TextProvider
    public let task: TextTask?
    public var tokens = TokenUsage()
    public var requests = 0
    public var missing = 0
}

public struct UsageLedger: Codable, Sendable {
    public private(set) var buckets: [UsageBucket] = []
    private var recordedAttemptIDs: Set<UUID> = []

    public init() {}

    private enum CodingKeys: CodingKey {
        case buckets, recordedAttemptIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        buckets = try container.decode([UsageBucket].self, forKey: .buckets)
        recordedAttemptIDs = try container.decodeIfPresent(Set<UUID>.self, forKey: .recordedAttemptIDs) ?? []
    }

    public func buckets(in scope: UsageScope) -> [UsageBucket] {
        switch scope {
        case .all: buckets
        case .session(let id): buckets.filter { $0.sessionID == id }
        case .unassigned: buckets.filter { $0.sessionID == nil }
        }
    }

    @discardableResult
    public mutating func record(_ tokens: TokenUsage?, attempt: UsageAttempt, calendar: Calendar = .current) -> Bool {
        guard let hour = calendar.dateInterval(of: .hour, for: attempt.startedAt)?.start,
              recordedAttemptIDs.insert(attempt.id).inserted else { return false }

        let index: Int
        if let existing = buckets.lastIndex(where: {
            $0.hour == hour && $0.sessionID == attempt.sessionID && $0.provider == attempt.provider && $0.task == attempt.task
        }) {
            index = existing
        } else {
            index = buckets.count
            buckets.append(UsageBucket(hour: hour, sessionID: attempt.sessionID, provider: attempt.provider, task: attempt.task))
        }
        buckets[index].requests += 1
        if let tokens {
            buckets[index].tokens += tokens
        } else {
            buckets[index].missing += 1
        }
        return true
    }

}
