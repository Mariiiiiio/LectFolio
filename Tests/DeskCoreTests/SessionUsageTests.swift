import XCTest
@testable import DeskCore

final class SessionUsageTests: XCTestCase {
    func testSameHourSessionsKeepLateReportsAndRetriesInTheirOriginalScope() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let hour = Date(timeIntervalSince1970: 1_800_000_000)
        let firstSession = UUID()
        let secondSession = UUID()
        let first = UsageAttempt(sessionID: firstSession, provider: .gemini, task: .translation,
                                 startedAt: hour.addingTimeInterval(3_599))
        let second = UsageAttempt(sessionID: secondSession, provider: .gemini, task: .translation,
                                  startedAt: hour.addingTimeInterval(3_599))
        let retry = UsageAttempt(sessionID: firstSession, provider: .gemini, task: .translation,
                                 startedAt: hour.addingTimeInterval(3_600))
        let connection = UsageAttempt(sessionID: nil, provider: .claude, task: nil, startedAt: hour)
        var ledger = UsageLedger()

        XCTAssertTrue(ledger.record(TokenUsage(input: 8, output: 4), attempt: second, calendar: calendar))
        XCTAssertTrue(ledger.record(nil, attempt: first, calendar: calendar))
        XCTAssertTrue(ledger.record(TokenUsage(input: 3, output: 2), attempt: retry, calendar: calendar))
        XCTAssertTrue(ledger.record(TokenUsage(input: 1, output: 1), attempt: connection, calendar: calendar))
        XCTAssertFalse(ledger.record(nil, attempt: first, calendar: calendar))

        var reloaded = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertFalse(reloaded.record(TokenUsage(input: 3, output: 2), attempt: retry, calendar: calendar))
        let firstBuckets = reloaded.buckets(in: .session(firstSession))
        let secondBuckets = reloaded.buckets(in: .session(secondSession))
        XCTAssertEqual(firstBuckets.map(\.hour), [hour, hour.addingTimeInterval(3_600)])
        XCTAssertEqual(firstBuckets.map(\.missing), [1, 0])
        XCTAssertEqual(firstBuckets.map(\.requests), [1, 1])
        XCTAssertEqual(firstBuckets.map(\.tokens.total), [0, 5])
        XCTAssertEqual(secondBuckets.map(\.hour), [hour])
        XCTAssertEqual(secondBuckets.map(\.tokens), [TokenUsage(input: 8, output: 4)])
        XCTAssertEqual(secondBuckets.map(\.requests), [1])
        XCTAssertEqual(reloaded.buckets(in: .unassigned).map(\.tokens.total), [2])
        XCTAssertEqual(reloaded.buckets(in: .all).reduce(0) { $0 + $1.tokens.total }, 19)
        XCTAssertEqual(reloaded.buckets(in: .all).reduce(0) { $0 + $1.requests }, 4)
    }

    func testLegacyHoursKeepTheirTotalsWithoutAssigningASession() throws {
        let legacy = Data("""
        {"buckets":[{"hour":0,"provider":"gemini","task":"summary","tokens":{"input":41,"output":17,"total":59},"requests":4,"missing":1}]}
        """.utf8)
        var ledger = try JSONDecoder().decode(UsageLedger.self, from: legacy)
        let prior = try XCTUnwrap(ledger.buckets(in: .unassigned).first)
        let sessionID = UUID()
        let attempt = UsageAttempt(sessionID: sessionID, provider: .gemini, task: .summary, startedAt: prior.hour)
        XCTAssertTrue(ledger.record(TokenUsage(input: 9, output: 5), attempt: attempt))

        let reloaded = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(reloaded.buckets(in: .unassigned), [prior])
        XCTAssertEqual(reloaded.buckets(in: .session(sessionID)).map(\.tokens.total), [14])
        XCTAssertEqual(reloaded.buckets(in: .all).reduce(0) { $0 + $1.tokens.total }, 73)
        XCTAssertEqual(reloaded.buckets(in: .all).reduce(0) { $0 + $1.requests }, 5)
        XCTAssertEqual(reloaded.buckets(in: .all).reduce(0) { $0 + $1.missing }, 1)
    }
}
