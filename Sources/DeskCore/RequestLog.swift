import Foundation

/// One cloud or CLI request, appended to Requests.jsonl so slow or failed requests can be traced later.
public struct RequestRecord: Codable, Equatable, Sendable {
    public var task: TextTask
    public var provider: TextProvider
    public var model: String
    public var started: Date
    public var ended: Date
    /// nil when the request succeeded.
    public var failure: String?

    public init(task: TextTask, provider: TextProvider, model: String, started: Date, ended: Date, failure: String?) {
        self.task = task; self.provider = provider; self.model = model
        self.started = started; self.ended = ended; self.failure = failure
    }

    public static func append(_ record: RequestRecord, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let line = try encoder.encode(record) + Data([10])
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
