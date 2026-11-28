import Foundation
import Translation

@MainActor
final class LocalCaptionTranslator: ObservableObject {
    enum State: String {
        case checking, downloadable, preparing, ready, unsupported, unavailable, failed

        var label: String {
            switch self {
            case .checking: return "正在檢查繁中語言資產"
            case .downloadable: return "繁中語言資產待下載 · 英文逐字稿可繼續"
            case .preparing: return "正在準備繁中語言資產 · 英文逐字稿可繼續"
            case .ready: return "本機繁中字幕已就緒"
            case .unsupported: return "系統不支援英文到繁中的本機翻譯"
            case .unavailable: return "目前無法取得 Apple 翻譯服務"
            case .failed: return "本機繁中翻譯未完成 · 英文逐字稿可繼續"
            }
        }
    }

    static let source = Locale.Language(identifier: "en")
    static let target = Locale.Language(identifier: "zh-Hant")
    @Published private(set) var state: State = .checking
    @Published var download: TranslationSession.Configuration?
    private(set) var failure: String?
    private var engine: TranslationSession?
    private let substitute: ((String) async throws -> String)?

    init(substitute: ((String) async throws -> String)? = nil) {
        self.substitute = substitute
    }

    func check() async {
        let wasPreparing = state == .preparing
        if substitute != nil { state = .ready; return }
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) { availability = LanguageAvailability(preferredStrategy: .lowLatency) }
        else { availability = LanguageAvailability() }
        let languages = await availability.supportedLanguages
        guard !languages.isEmpty else {
            if !wasPreparing { state = .unavailable }
            return
        }
        switch await availability.status(from: Self.source, to: Self.target) {
        case .installed:
            if engine == nil {
                if #available(macOS 26.4, *) {
                    engine = TranslationSession(installedSource: Self.source, target: Self.target, preferredStrategy: .lowLatency)
                } else {
                    engine = TranslationSession(installedSource: Self.source, target: Self.target)
                }
            }
            failure = nil
            state = .ready
            if wasPreparing { download = nil }
        case .supported: if !wasPreparing { state = .downloadable }
        case .unsupported: state = .unsupported
        @unknown default: state = .unavailable
        }
    }

    func requestDownload() {
        guard state == .downloadable else { return }
        state = .preparing
        if #available(macOS 26.4, *) {
            download = .init(source: Self.source, target: Self.target, preferredStrategy: .lowLatency)
        } else {
            download = .init(source: Self.source, target: Self.target)
        }
    }

    func prepare(using session: TranslationSession) async {
        do {
            try await session.prepareTranslation()
            state = .checking
            await check()
        } catch {
            guard !Task.isCancelled, state != .ready else { return }
            failure = error.localizedDescription
            state = .downloadable
        }
        download = nil
    }

    func translate(_ english: String) async throws -> String {
        if let substitute { return try await substitute(english) }
        guard let engine, state == .ready else { throw TranslationError.notInstalled }
        do {
            let response = try await engine.translate(english)
            try Task.checkCancellation()
            guard response.targetLanguage.maximalIdentifier == Self.target.maximalIdentifier,
                  !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationError.unsupportedTargetLanguage
            }
            return response.targetText
        } catch TranslationError.nothingToTranslate {
            throw TranslationError.nothingToTranslate
        } catch TranslationError.unableToIdentifyLanguage {
            throw TranslationError.unableToIdentifyLanguage
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            failure = error.localizedDescription
            self.engine = nil
            switch error {
            case TranslationError.notInstalled: state = .downloadable
            default: state = .failed
            }
            throw error
        }
    }
}
