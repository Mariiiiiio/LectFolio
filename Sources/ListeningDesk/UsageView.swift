import Charts
import DeskCore
import SwiftUI

struct UsageView: View {
    let ledger: UsageLedger
    let storageError: String?
    let preview: Bool
    let sessions: [Session]
    @Environment(\.dismiss) private var dismiss
    @State private var scope: UsageScope
    @State private var provider: TextProvider?
    @State private var task: TaskFilter = .all
    @State private var hours: Int?

    init(ledger: UsageLedger, storageError: String?, preview: Bool = false,
         sessions: [Session] = [], initialSessionID: UUID? = nil) {
        self.ledger = ledger
        self.storageError = storageError
        self.preview = preview
        self.sessions = sessions
        _scope = State(initialValue: initialSessionID.map(UsageScope.session) ?? .all)
    }

    private enum TaskFilter: Hashable {
        case all, other, task(TextTask)

        func includes(_ task: TextTask?) -> Bool {
            switch self {
            case .all: true
            case .other: task == nil
            case .task(let selected): task == selected
            }
        }
    }

    private struct Totals {
        var tokens = TokenUsage()
        var requests = 0
        var missing = 0

        mutating func add(_ bucket: UsageBucket) {
            tokens += bucket.tokens
            requests += bucket.requests
            missing += bucket.missing
        }
    }

    private struct Hour: Identifiable {
        let id: Date
        let totals: Totals
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("用量分析").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }
            }
            Picker("範圍", selection: $scope) {
                Text("全 App").tag(UsageScope.all)
                Text("未歸屬場次").tag(UsageScope.unassigned)
                ForEach(sessions) { session in
                    Text("\(session.title) · \(session.created.formatted(.dateTime.month().day().hour().minute()))")
                        .tag(UsageScope.session(session.id))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("usage-scope")
            .onChange(of: scope) {
                provider = nil
                task = .all
                hours = nil
            }
            ScrollView {
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 18) {
                        localDetail(at: context.date)
                    }.padding(.trailing, 8)
                }
            }
            .id(scope)
        }
        .padding(24)
        .frame(width: 760, height: 690)
    }

    private func localDetail(at now: Date) -> some View {
        let currentHour = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        let window = hours.map {
            currentHour.addingTimeInterval(-3600 * Double($0 - 1))..<currentHour.addingTimeInterval(3600)
        }
        let scoped = ledger.buckets(in: scope)
        let buckets = scoped.filter {
            (window?.contains($0.hour) ?? true) &&
            (provider == nil || $0.provider == provider) && task.includes($0.task)
        }
        let totals = buckets.reduce(into: Totals()) { $0.add($1) }
        let lifetime = scoped.reduce(into: Totals()) { $0.add($1) }
        let rows = Dictionary(grouping: buckets, by: \.hour).map { date, group in
            Hour(id: date, totals: group.reduce(into: Totals()) { $0.add($1) })
        }.sorted { $0.id > $1.id }

        return VStack(alignment: .leading, spacing: 12) {
            Text(scopeTitle).font(.headline)
            Text("累計 \(lifetime.tokens.total.formatted()) tokens · \(lifetime.requests.formatted()) 次請求")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Picker("期間", selection: $hours) {
                    Text("全部時間").tag(nil as Int?)
                    Text("最近 24 小時").tag(Optional(24))
                    Text("最近 7 天").tag(Optional(168))
                }
                Picker("供應商", selection: $provider) {
                    Text("全部").tag(nil as TextProvider?)
                    ForEach(TextProvider.allCases) { Text($0.title).tag(Optional($0)) }
                }
                Picker("任務", selection: $task) {
                    Text("全部").tag(TaskFilter.all)
                    ForEach(TextTask.allCases) { Text($0.title).tag(TaskFilter.task($0)) }
                    if scoped.contains(where: { $0.task == nil }) {
                        Text("連線測試／其他").tag(TaskFilter.other)
                    }
                }
            }
            HStack(spacing: 32) {
                metric("總 token", totals.tokens.total)
                metric("輸入", totals.tokens.input)
                metric("輸出", totals.tokens.output)
                metric("請求", totals.requests)
                metric("未回報", totals.missing)
            }
            if let newest = rows.first?.id, let oldest = rows.last?.id {
                Chart(rows) { row in
                    BarMark(x: .value("小時", row.id, unit: .hour), y: .value("Token", row.totals.tokens.total))
                        .foregroundStyle(Color.teal)
                        .accessibilityLabel(row.id.formatted(.dateTime.month().day().hour().minute()))
                        .accessibilityValue(row.totals.tokens.total.formatted() + " token")
                }
                .chartXScale(domain: (window?.lowerBound ?? oldest)...(window?.upperBound ?? newest.addingTimeInterval(3600)))
                .frame(height: 140)
                Table(rows) {
                    TableColumn("小時") { row in
                        Text(row.id.formatted(.dateTime.month().day().hour().minute()))
                    }
                    TableColumn("輸入") { row in Text(row.totals.tokens.input.formatted()) }
                    TableColumn("輸出") { row in Text(row.totals.tokens.output.formatted()) }
                    TableColumn("總 token") { row in Text(row.totals.tokens.total.formatted()) }
                    TableColumn("請求") { row in Text(row.totals.requests.formatted()) }
                    TableColumn("未回報") { row in Text(row.totals.missing.formatted()) }
                }.frame(height: 180)
            } else {
                ContentUnavailableView("沒有符合條件的用量紀錄", systemImage: "chart.bar")
                    .frame(height: 145)
            }
            Text("新紀錄按請求送出時間歸入小時。未回報的請求仍計入請求數。")
                .font(.caption).foregroundStyle(.secondary)
            if scope == .unassigned {
                Text("包含連線測試、未指定場次的講義處理，以及沒有場次資訊的舊紀錄。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let storageError { Text(storageError).font(.caption).foregroundStyle(.orange) }
        }
    }

    private var scopeTitle: String {
        switch scope {
        case .all: "\(AppBrand.name) token 明細"
        case .unassigned: "未歸屬場次用量"
        case .session(let id): sessions.first { $0.id == id }.map { $0.title + " · 場次用量" } ?? "場次用量"
        }
    }

    private func metric(_ label: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(count.formatted()).font(.title2.monospacedDigit())
        }
    }

}
