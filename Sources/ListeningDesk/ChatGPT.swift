import AppKit
import Network
import Security
import DeskCore

private struct Credentials: Codable {
    var clientID: String
    var subject: String
    var email: String
    var accessToken: String
    var refreshToken: String
    var idToken: String
    var expires: Date
    var earliestRefresh: Date?
    var scopes: String
}

private struct Registration: Codable {
    var clientID: String
    var subject: String
    var email: String
}

struct ModelChoice: Identifiable, Decodable {
    var slug: String
    var display_name: String
    var visibility: String?
    var id: String { slug }
}

@MainActor
final class ChatGPT: ObservableObject {
    @Published private(set) var email: String?
    @Published private(set) var signingIn = false
    @Published private(set) var signingOut = false
    @Published private(set) var models: [ModelChoice] = []
    @Published var routing = ModelRouting() {
        didSet {
            if let data = try? JSONEncoder().encode(routing) {
                defaults.set(data, forKey: "taskModelRouting")
            }
        }
    }
    private var credentials: Credentials?
    private var registration: Registration?
    private let session: URLSession
    private let defaults: UserDefaults
    private var callback: LoopbackCallback?
    private var refreshTask: Task<Credentials, Error>?
    private let keychainService = "local.Lectfolio.ChatGPT"
    /// The client ID OpenAI issues when the commercial "Sign in with ChatGPT" application is approved.
    /// While nil, sign-in uses the open-source flow (`dynamic_agent_client`), which OpenAI allows only for local personal use.
    static let issuedClientID: String? = nil
    /// The commercial build offers ChatGPT only with an issued client ID.
    static var available: Bool { issuedClientID != nil }
    private let hostID: String

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        // A streamed final review over a whole lecture can run for minutes; a stalled stream still fails after 60 s of silence.
        configuration.timeoutIntervalForResource = 390
        session = URLSession(configuration: configuration)
        let host = defaults.string(forKey: "agentHost") ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(host, forKey: "agentHost"); hostID = host
        if let data = defaults.data(forKey: "taskModelRouting"),
           let saved = try? JSONDecoder().decode(ModelRouting.self, from: data) {
            routing = saved
        }
        if let data = defaults.data(forKey: "registration") {
            registration = try? JSONDecoder().decode(Registration.self, from: data)
        }
        // Keychain access is deferred until the user explicitly connects.
    }

    func connect() async throws {
        guard !signingIn, !signingOut else { return }
        signingIn = true
        defer { signingIn = false; callback?.cancel(); callback = nil }
        if credentials == nil, let saved = try readCredentials() {
            credentials = saved; email = saved.email
            registration = Registration(clientID: saved.clientID, subject: saved.subject, email: saved.email)
            do { try await loadModels(); return } catch let error as InferenceError where error.requiresAction {
                credentials = nil; email = nil
            }
        }
        let state = try Identity.random(), nonce = try Identity.random(), verifier = try Identity.random()
        let listener = LoopbackCallback(state: state)
        callback = listener
        let redirect = try await listener.start()
        let existing = credentials
        let registered = registration.flatMap { Self.issuedClientID == nil || $0.clientID == Self.issuedClientID ? $0 : nil }
        let clientID = Self.issuedClientID ?? registered?.clientID
        var params = [
            "client_id": clientID ?? "dynamic_agent_client",
            "ext_agent_host_id": hostID, "response_type": "code", "redirect_uri": redirect,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource": "https://api.openai.com/v1", "state": state, "nonce": nonce,
            "code_challenge_method": "S256", "code_challenge": Identity.challenge(verifier)
        ]
        if let existing { params["id_token_hint"] = existing.idToken }
        if clientID == nil { params["agent_name_hint"] = AppBrand.name }
        var url = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        url.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard NSWorkspace.shared.open(url.url!) else { throw DeskError.message("無法開啟瀏覽器登入。") }
        let result = try await listener.wait()
        let client = result["client_id"] ?? clientID
        guard let client, client != "dynamic_agent_client", !client.isEmpty,
              clientID == nil || client == clientID,
              let code = result["code"] else { throw DeskError.message("登入註冊未完成，請重試。") }
        let tokens = try await tokenRequest([
            "grant_type": "authorization_code", "client_id": client, "code": code,
            "code_verifier": verifier, "redirect_uri": redirect, "resource": "https://api.openai.com/v1"
        ])
        let new = try await validatedCredentials(tokens, client: client, nonce: nonce, old: existing)
        guard registered == nil || registered?.subject == new.subject else { throw DeskError.message("登入帳號與已保存的註冊不符。") }
        try saveCredentials(new); credentials = new; email = new.email
        try await loadModels()
    }

    func disconnect() async throws -> Bool {
        guard !signingOut else { return false }
        signingOut = true
        defer { signingOut = false }
        callback?.cancel(); refreshTask?.cancel(); refreshTask = nil
        let old = credentials
        credentials = nil; email = nil; models = []
        var revoked = old == nil
        if let old {
            do {
                let (data, response) = try await session.data(from: URL(string: "https://auth.openai.com/.well-known/openid-configuration")!)
                try check(response, data: data)
                let discovery = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                guard let address = discovery?["revocation_endpoint"] as? String,
                      let endpoint = URL(string: address), endpoint.scheme == "https", endpoint.host == "auth.openai.com" else {
                    throw DeskError.message("無法確認授權撤銷端點。")
                }
                var request = URLRequest(url: endpoint)
                request.httpMethod = "POST"; request.timeoutInterval = 15
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
                request.httpBody = Data(["token": old.refreshToken, "token_type_hint": "refresh_token", "client_id": old.clientID]
                    .map { $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "&").utf8)
                let (body, result) = try await session.data(for: request)
                try check(result, data: body); revoked = true
            } catch { revoked = false }
        }
        let status = SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DeskError.message("無法移除鑰匙圈中的登入資訊。") }
        return revoked
    }

    func cancelSignIn() { callback?.cancel() }

    func loadModels() async throws {
        let token = try await accessToken()
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        struct Catalog: Decodable { var models: [ModelChoice] }
        models = try JSONDecoder().decode(Catalog.self, from: data).models.filter { $0.visibility == "list" }
        guard !models.isEmpty else { throw DeskError.message("此帳號目前沒有可使用的訂閱模型。") }
    }

    func infer(task: TextTask, instructions: String, input: String, reportUsage: (TokenUsage?) -> Void) async throws -> String {
        let selectedModel = try routing.validatedModel(for: task, available: models.map(\.slug))
        let token = try await accessToken()
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": selectedModel, "store": false, "stream": true,
            "instructions": instructions,
            "input": [["role": "user", "content": input]]
        ])
        var stream = ResponseStream()
        defer { reportUsage(stream.usage) }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw InferenceError(code: "invalid_response") }
        guard http.statusCode == 200 else {
            var data = Data()
            for try await byte in bytes { if data.count >= 32_768 { break }; data.append(byte) }
            try check(response, data: data)
            throw InferenceError(code: "http_\(http.statusCode)")
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            try stream.consume(Data(payload.utf8))
        }
        return try stream.result()
    }

    private func accessToken() async throws -> String {
        guard let old = credentials else { throw InferenceError(code: "authentication_required") }
        if old.expires.timeIntervalSinceNow > 90 { return old.accessToken }
        if let refreshTask { return try await refreshTask.value.accessToken }
        if let earliest = old.earliestRefresh, earliest > Date(), old.expires > Date() { return old.accessToken }
        let task = Task { @MainActor in
            let tokens = try await self.tokenRequest([
                "grant_type": "refresh_token", "refresh_token": old.refreshToken,
                "client_id": old.clientID, "resource": "https://api.openai.com/v1"
            ])
            let renewed = try await self.validatedCredentials(tokens, client: old.clientID, nonce: nil, old: old)
            try Task.checkCancellation()
            try self.saveCredentials(renewed)
            self.credentials = renewed
            return renewed
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value.accessToken
    }

    private func validatedCredentials(_ data: [String: Any], client: String, nonce: String?, old: Credentials?) async throws -> Credentials {
        guard let access = data["access_token"] as? String,
              let refresh = data["refresh_token"] as? String,
              let expires = data["expires_in"] as? Double,
              let scopes = data["scope"] as? String ?? old?.scopes,
              scopes.split(separator: " ").contains("chatgpt.tokens.use.direct"),
              data["token_type"] as? String == "Bearer" else { throw InferenceError(code: "subscription_permission_missing") }
        var subject = old?.subject, email = old?.email
        let idToken = data["id_token"] as? String
        if let idToken {
            let (keys, response) = try await session.data(from: URL(string: "https://auth.openai.com/.well-known/jwks.json")!)
            try check(response, data: keys)
            let claims = try Identity.validate(idToken, jwks: keys, clientID: client, nonce: nonce)
            subject = claims["sub"] as? String
            email = claims["email"] as? String ?? "已連接 ChatGPT"
        } else if nonce != nil { throw DeskError.message("登入缺少身分驗證資訊。") }
        guard let subject, old == nil || old?.subject == subject else { throw DeskError.message("登入帳號與原授權不符。") }
        return Credentials(clientID: client, subject: subject, email: email ?? "已連接 ChatGPT",
                           accessToken: access, refreshToken: refresh, idToken: idToken ?? old!.idToken,
                           expires: Date().addingTimeInterval(expires),
                           earliestRefresh: (data["earliest_refresh_at"] as? Double).map(Date.init(timeIntervalSince1970:)), scopes: scopes)
    }

    private func tokenRequest(_ values: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = Data(values.map { $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "&").utf8)
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DeskError.message("登入回應無效。") }
        return result
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw InferenceError(code: "invalid_response") }
        guard (200..<300).contains(http.statusCode) else {
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let error = body?["error"] as? [String: Any]
            let code = error?["code"] as? String ?? body?["error"] as? String ?? "http_\(http.statusCode)"
            // Report only the machine-readable code, never response bodies or credentials.
            throw InferenceError(code: String(code.prefix(100)))
        }
    }

    private func readCredentials() throws -> Credentials? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService,
                                          kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne] as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw DeskError.message("無法讀取鑰匙圈中的登入資訊。") }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }
    private func saveCredentials(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService, kSecAttrAccount: "primary"]
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query; insert[kSecValueData] = data
            insert[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw DeskError.message("無法將登入資訊存入鑰匙圈。") }
        registration = Registration(clientID: credentials.clientID, subject: credentials.subject, email: credentials.email)
        defaults.set(try JSONEncoder().encode(registration), forKey: "registration")
    }
}

@MainActor
private final class LoopbackCallback {
    private var listener: NWListener?
    private var result: Result<[String: String], Error>?
    private var waiter: CheckedContinuation<[String: String], Error>?
    private var timer: Task<Void, Never>?
    private var startWaiter: CheckedContinuation<UInt16, Error>?
    private let state: String
    init(state: String) { self.state = state }
    func start() async throws -> String {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.receive(connection, data: Data()) }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            startWaiter = continuation
            listener.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in
                    guard let self, let waiting = self.startWaiter else { return }
                    switch status {
                    case .ready: self.startWaiter = nil; waiting.resume(returning: listener.port!.rawValue)
                    case .failed(let error): self.startWaiter = nil; waiting.resume(throwing: error)
                    case .cancelled: self.startWaiter = nil; waiting.resume(throwing: CancellationError())
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled else { return }
            self?.finish(.failure(DeskError.message("登入已逾時，請重試。")))
        }
        return "http://127.0.0.1:\(port)/auth/callback"
    }
    func wait() async throws -> [String: String] {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func cancel() { finish(.failure(CancellationError())) }
    private func finish(_ value: Result<[String: String], Error>) {
        guard result == nil else { return }
        result = value; waiter?.resume(with: value); waiter = nil
        startWaiter?.resume(throwing: CancellationError()); startWaiter = nil
        timer?.cancel(); timer = nil; listener?.cancel(); listener = nil
    }
    private func receive(_ connection: NWConnection, data: Data) {
        if data.isEmpty { connection.start(queue: .main) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] chunk, _, complete, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                var accumulated = data; accumulated.append(chunk ?? Data())
                guard accumulated.count <= 16384, error == nil else { connection.cancel(); return }
                guard let request = String(data: accumulated, encoding: .utf8), request.contains("\r\n\r\n") else {
                    if complete { connection.cancel() } else { self.receive(connection, data: accumulated) }
                    return
                }
                let words = request.components(separatedBy: "\r\n")[0].split(separator: " ")
                guard words.count == 3, words[0] == "GET",
                      let url = URLComponents(string: "http://127.0.0.1" + words[1]), url.path == "/auth/callback" else {
                    connection.cancel(); return
                }
                let items = url.queryItems ?? []
                guard Set(items.map(\.name)).count == items.count else { connection.cancel(); return }
                let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
                guard values["state"] == self.state else { connection.cancel(); return }
                let body = "<!doctype html><meta charset=utf-8><title>\(AppBrand.name)</title><p>已收到登入回應。請回到 \(AppBrand.name) 查看驗證結果。</p>"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nContent-Security-Policy: default-src 'none'\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if values["error"] != nil { self.finish(.failure(DeskError.message("登入未授權。可以繼續使用本機逐字稿，或再次登入。"))) }
                else { self.finish(.success(values)) }
            }
        }
    }
}
