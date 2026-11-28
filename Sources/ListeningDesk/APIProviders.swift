import Foundation
import Security
import DeskCore

/// Claude and Gemini through the user's own API keys. Keys live in the Keychain; requests go straight to each provider.
@MainActor
final class APIProviders: ObservableObject {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    struct KeyStore {
        var exists: (TextProvider) -> Bool
        var read: (TextProvider) throws -> String?
        var write: (TextProvider, String?) throws -> Void
    }

    @Published private(set) var connected: Set<TextProvider> = []
    /// Providers with a stored key. A key is stored only after the provider accepted it.
    @Published private(set) var hasKey: Set<TextProvider>
    @Published private(set) var verifying: Set<TextProvider> = []
    /// Requests in flight per provider. Several may run at once, so a classroom question
    /// does not wait behind a translation routed to the same provider.
    @Published private var running: [TextProvider: Int] = [:]
    /// Three overlapping Gemini requests ran no slower than one at a time on 2026-11-23; more is untested.
    static let concurrentLimit = 3
    var busy: Set<TextProvider> { Set(running.filter { $0.value > 0 }.keys) }
    @Published private(set) var status: [TextProvider: String] = [:]
    @Published private(set) var modelCatalogs: [TextProvider: ModelCatalog] = [:]
    private let transport: Transport
    private let keys: KeyStore
    private var cachedKeys: [TextProvider: String] = [:]
    private var checks: [TextProvider: Task<String, Error>] = [:]
    private var checkIDs: [TextProvider: UUID] = [:]
    private var modelRefreshIDs: [TextProvider: UUID] = [:]
    private var lastModelLists: [TextProvider: ModelCatalog] = [:]

    init(transport: Transport? = nil, keys: KeyStore = .keychain) {
        let session = URLSession(configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            // A whole-lecture final review can take minutes; a stalled response still fails after the request timeout.
            configuration.timeoutIntervalForResource = 420
            return configuration
        }())
        self.transport = transport ?? { try await session.data(for: $0) }
        self.keys = keys
        hasKey = Set([TextProvider.claude, .gemini].filter(keys.exists))
    }

    func canInfer(_ provider: TextProvider) -> Bool { checks[provider] == nil && hasKey.contains(provider) }

    /// Asks the provider for its model list with the new key and stores the key only if that succeeds.
    func saveKey(_ value: String, for provider: TextProvider) async throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { throw DeskError.message("請貼上完整的 API key。") }
        guard !verifying.contains(provider) else { return }
        verifying.insert(provider)
        defer { verifying.remove(provider) }
        status[provider] = "正在向 \(provider.title) 驗證 API key…"
        let options: [ModelOption]
        do {
            let (data, response) = try await transport(ProviderAPI.modelList(provider, key: key))
            options = try ProviderAPI.models(provider, data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            guard !options.isEmpty else { throw DeskError.message("\(provider.title) · 此 API key 沒有可用的文字模型。") }
            try keys.write(provider, key)
        } catch {
            status[provider] = error is ProviderKeyRejected ? error.localizedDescription
                : "無法驗證 API key，未儲存。\(error.localizedDescription)"
            throw error
        }
        cachedKeys[provider] = key
        hasKey.insert(provider)
        reset(provider)
        modelCatalogs[provider] = .ready(options)
        lastModelLists[provider] = .ready(options)
        status[provider] = "API key 已驗證並儲存"
    }

    func removeKey(_ provider: TextProvider) {
        checks[provider]?.cancel()
        do {
            try keys.write(provider, nil)
            status[provider] = "已移除 API key"
        } catch {
            status[provider] = error.localizedDescription
        }
        cachedKeys[provider] = nil
        hasKey.remove(provider)
        reset(provider)
    }

    private func reset(_ provider: TextProvider) {
        connected.remove(provider)
        modelRefreshIDs[provider] = nil
        modelCatalogs[provider] = nil
        lastModelLists[provider] = nil
    }

    private func key(_ provider: TextProvider) throws -> String {
        if let key = cachedKeys[provider] { return key }
        guard let key = try keys.read(provider) else {
            hasKey.remove(provider)
            throw DeskError.message("\(provider.title) · 尚未輸入 API key。")
        }
        cachedKeys[provider] = key
        return key
    }

    func connect(_ provider: TextProvider, model: String, reportUsage: @escaping (TokenUsage?) -> Void) async {
        guard !busy.contains(provider), checks[provider] == nil else { return }
        connected.remove(provider)
        status[provider] = "正在驗證 API key 與模型…"
        let id = UUID()
        let check = Task {
            try await self.runInference(provider: provider, model: model, instructions: "Reply only READY.",
                                        input: "Connection test.", seconds: 60, reportUsage: reportUsage)
        }
        checks[provider] = check; checkIDs[provider] = id
        defer {
            if checkIDs[provider] == id { checks[provider] = nil; checkIDs[provider] = nil }
        }
        do {
            _ = try await check.value
            guard !check.isCancelled else { return }
            connected.insert(provider); status[provider] = "連線測試成功"
        } catch {
            if !check.isCancelled { handleFailure(error, provider: provider, model: model) }
        }
    }

    func modelOptions(for provider: TextProvider) -> [ModelOption] {
        lastModelLists[provider]?.options ?? []
    }

    func refreshModels(_ provider: TextProvider) async {
        guard provider != .gpt, modelRefreshIDs[provider] == nil else { return }
        guard hasKey.contains(provider) else { modelCatalogs[provider] = .noKey; return }
        let id = UUID()
        let previous = modelCatalogs[provider]
        modelRefreshIDs[provider] = id
        modelCatalogs[provider] = .loading
        var catalog: ModelCatalog
        do {
            let (data, response) = try await transport(ProviderAPI.modelList(provider, key: try key(provider)))
            let options = try ProviderAPI.models(provider, data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            catalog = options.isEmpty ? .failed("此 API key 沒有可用的文字模型。") : .ready(options)
        } catch is ProviderKeyRejected {
            catalog = .noKey
        } catch {
            catalog = .failed(error.localizedDescription)
        }
        guard modelRefreshIDs[provider] == id else { return }
        modelRefreshIDs[provider] = nil
        guard !Task.isCancelled else { modelCatalogs[provider] = previous; return }
        modelCatalogs[provider] = catalog
        if case .ready = catalog { lastModelLists[provider] = catalog }
        if catalog == .noKey, hasKey.contains(provider) {
            removeKey(provider)
            status[provider] = ProviderKeyRejected(provider: provider).localizedDescription + " 已移除這組 key。"
        }
    }

    private func handleFailure(_ error: Error, provider: TextProvider, model: String) {
        if error is ProviderKeyRejected {
            connected.remove(provider)
            modelCatalogs[provider] = .noKey
        } else if error is ModelRejected {
            let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
            var options = modelOptions(for: provider).filter { $0.id != id }
            options.append(ModelOption(id: id, name: modelOptions(for: provider).first { $0.id == id }?.name ?? id, available: false))
            modelRefreshIDs[provider] = nil
            modelCatalogs[provider] = .ready(options)
            lastModelLists[provider] = .ready(options)
        }
        status[provider] = error.localizedDescription
    }

    func cancelChecks() async {
        let tasks = Array(checks.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { _ = try? await task.value }
    }

    /// `seconds` bounds the model's answer; the request gets thirty seconds more for the network.
    func infer(provider: TextProvider, model: String, instructions: String, input: String, seconds: Int = 90,
               reportUsage: (TokenUsage?) -> Void) async throws -> String {
        guard canInfer(provider) else { throw DeskError.message("供應商目前無法使用。請確認 API key 或測試連線。") }
        do {
            let result = try await runInference(provider: provider, model: model, instructions: instructions, input: input,
                                                seconds: seconds, reportUsage: reportUsage)
            connected.insert(provider)
            status[provider] = "已連接"
            return result
        } catch {
            if !Task.isCancelled { handleFailure(error, provider: provider, model: model) }
            throw error
        }
    }

    private func runInference(provider: TextProvider, model: String, instructions: String, input: String, seconds: Int,
                              reportUsage: (TokenUsage?) -> Void) async throws -> String {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let reason = (lastModelLists[provider] ?? .idle).selectionIssue(for: model, provider: provider) {
            throw DeskError.message(reason)
        }
        let request = try ProviderAPI.inference(provider, key: try key(provider), model: model, instructions: instructions,
                                                input: input, timeout: TimeInterval(seconds + 30))
        while running[provider, default: 0] >= Self.concurrentLimit {
            try await Task.sleep(for: .milliseconds(100))
        }
        running[provider, default: 0] += 1
        defer { running[provider, default: 1] -= 1 }
        var usage: TokenUsage?
        defer { reportUsage(usage) }
        let (data, response) = try await transport(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = try ProviderAPI.reply(provider, data: data, status: status)
        usage = reply.usage
        return reply.text
    }
}

extension APIProviders {
    /// Sample providers for `--preview`: keys and model lists are in memory and no request leaves the Mac.
    static func preview() -> APIProviders {
        let api = APIProviders(transport: { _ in throw DeskError.message("示範預覽不會送出請求。") },
                               keys: .memory([.claude: "preview", .gemini: "preview"]))
        let models: [TextProvider: [ModelOption]] = [
            .claude: [ModelOption(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"), ModelOption(id: "claude-haiku-5-5", name: "Claude Haiku 5.5")],
            .gemini: [ModelOption(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash")]
        ]
        for (provider, options) in models {
            api.modelCatalogs[provider] = .ready(options)
            api.lastModelLists[provider] = .ready(options)
            api.connected.insert(provider)
            api.status[provider] = "示範資料 · 已連接"
        }
        return api
    }
}

extension APIProviders.KeyStore {
    static func memory(_ keys: [TextProvider: String]) -> Self {
        Self(exists: { keys[$0] != nil }, read: { keys[$0] }, write: { _, _ in })
    }

    private static let service = "local.Lectfolio.APIKey"

    private static func query(_ provider: TextProvider) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: provider.rawValue]
    }

    /// `exists` reads attributes only, so launching the app never asks for Keychain access to the secret itself.
    static let keychain = Self(
        exists: { provider in
            var query = query(provider); query[kSecReturnAttributes] = true
            return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
        },
        read: { provider in
            var query = query(provider); query[kSecReturnData] = true; query[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw DeskError.message("無法讀取鑰匙圈中的 API key。") }
            return String(decoding: data, as: UTF8.self)
        },
        write: { provider, key in
            let base = query(provider)
            guard let key else {
                let status = SecItemDelete(base as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw DeskError.message("無法移除鑰匙圈中的 API key。") }
                return
            }
            let data = Data(key.utf8)
            var status = SecItemUpdate(base as CFDictionary, [kSecValueData: data] as CFDictionary)
            if status == errSecItemNotFound {
                var insert = base; insert[kSecValueData] = data
                insert[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(insert as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw DeskError.message("無法把 API key 存入鑰匙圈。") }
        })
}
