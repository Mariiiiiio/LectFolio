import DeskCore
@testable import ListeningDesk
import XCTest

/// Replays a lecture against stand-in providers and writes caption latencies to LANE_MEASURE_OUTPUT.
/// Skipped unless that variable is set, because one run takes several real minutes.
final class LaneMeasurement: XCTestCase {
    private struct Timing: Encodable {
        var mode: String
        var captions: Int
        var firstChinese: Summary
        var finalChinese: Summary
        var finalWaiting: Summary
        var finalRunning: Summary
        var unfinished: Int
        var requests: [Request]
    }
    private struct Summary: Encodable { var p50: Double; var p95: Double; var max: Double; var count: Int }
    private struct Request: Encodable { var task: String; var start: Double; var end: Double }

    @MainActor
    func testMeasureCaptionLatencyUnderSummaryLoad() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["LANE_MEASURE_OUTPUT"] else { throw XCTSkip("Set LANE_MEASURE_OUTPUT to run.") }
        let summarySeconds = Double(environment["LANE_SUMMARY_SECONDS"] ?? "") ?? 60
        let translationSeconds = Double(environment["LANE_TRANSLATION_SECONDS"] ?? "") ?? 2
        let lectureSeconds = Double(environment["LANE_LECTURE_SECONDS"] ?? "") ?? 150
        let modes = (environment["LANE_MODES"] ?? "legacy,review").split(separator: ",").compactMap { DeskModel.CaptionMode(rawValue: String($0)) }
        var results: [Timing] = []
        for mode in modes {
            results.append(try await run(mode: mode, summary: summarySeconds, translation: translationSeconds, lecture: lectureSeconds))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(results).write(to: URL(fileURLWithPath: output))
    }

    @MainActor
    private func run(mode: DeskModel.CaptionMode, summary: Double, translation: Double, lecture: Double) async throws -> Timing {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lane-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "local.ListeningDesk.Lanes.\(UUID())"))
        let local = LocalCaptionTranslator { english in
            try await Task.sleep(for: .milliseconds(40))
            return "本機 \(english)"
        }
        let model = DeskModel(supportDirectory: home, defaults: defaults, captionMode: mode, localCaptions: local)
        model.isReplayingCaptions = true
        let clock = ContinuousClock(), origin = clock.now
        func now() -> Double { let d = origin.duration(to: clock.now); return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
        var requests: [Request] = []
        model.replayProvider = { task, _, input in
            let start = now()
            try await Task.sleep(for: .seconds(task == .translation ? translation : summary))
            requests.append(Request(task: task.rawValue, start: start, end: now()))
            let ids = Self.uuids(in: input)
            if task == .translation {
                let rows = ids.map { #"{"id":"\#($0)","chinese":"雲端譯文","reason":""}"# }.joined(separator: ",")
                return rows.isEmpty ? "雲端暫時譯文" : #"{"translations":[\#(rows)]}"#
            }
            return #"{"notes":[{"id":"overview","text":"替身摘要","sourceIDs":["\#(ids.first ?? "")"]}]}"#
        }
        await model.checkCaptionAssets()

        var finalized: [UUID: Double] = [:], first: [UUID: Double] = [:], done: [UUID: Double] = [:]
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                let t = now()
                for row in model.session.transcripts {
                    if finalized[row.id] == nil { finalized[row.id] = t }
                    if first[row.id] == nil, row.chinese != nil { first[row.id] = t }
                    let reviewed = mode == .review ? row.captionAudit?.review != nil : row.chinese != nil
                    if done[row.id] == nil, reviewed { done[row.id] = t }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        var position = 0.0, index = 0, summaries: Set<Int> = []
        while position < lecture {
            let words = "Sentence \(index) explains how the cash conversion cycle changes when sales grow"
            model.receive(String(words.prefix(30)), start: position, end: position + 1.5, final: false)
            try await Task.sleep(for: .seconds(1.5))
            model.receive(words + ".", start: position, end: position + 3, final: true)
            try await Task.sleep(for: .seconds(1.5))
            position += 3; index += 1
            for mark in [10, 130] where Int(position) >= mark && !summaries.contains(mark) {
                summaries.insert(mark); model.requestSummary()
            }
        }
        try await Task.sleep(for: .seconds(translation * 2 + 1))
        watcher.cancel()
        await model.shutdown()

        let ids = Array(finalized.keys)
        let firstLatency = ids.compactMap { id in first[id].map { $0 - finalized[id]! } }
        let finalLatency = ids.compactMap { id in done[id].map { $0 - finalized[id]! } }
        var waiting: [Double] = [], running: [Double] = []
        for id in ids {
            guard let end = done[id], let start = finalized[id],
                  let request = requests.filter({ $0.task == "translation" && $0.end <= end + 0.06 && $0.end >= start }).min(by: { $0.end < $1.end })
            else { continue }
            waiting.append(max(0, request.start - start)); running.append(request.end - request.start)
        }
        return Timing(mode: mode.rawValue, captions: ids.count, firstChinese: Self.summary(firstLatency),
                      finalChinese: Self.summary(finalLatency), finalWaiting: Self.summary(waiting),
                      finalRunning: Self.summary(running), unfinished: ids.count - finalLatency.count,
                      requests: requests.sorted { $0.start < $1.start })
    }

    private static func uuids(in text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}")
        var seen: [String] = []
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let id = String(text[Range(match.range, in: text)!])
            if !seen.contains(id) { seen.append(id) }
        }
        return seen
    }

    private static func summary(_ values: [Double]) -> Summary {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return Summary(p50: -1, p95: -1, max: -1, count: 0) }
        func pick(_ q: Double) -> Double { (sorted[min(sorted.count - 1, Int(q * Double(sorted.count)))] * 100).rounded() / 100 }
        return Summary(p50: pick(0.5), p95: pick(0.95), max: (sorted.last! * 100).rounded() / 100, count: sorted.count)
    }
}
