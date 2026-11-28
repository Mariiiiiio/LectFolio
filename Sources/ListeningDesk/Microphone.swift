import AVFoundation
import Speech
import DeskCore

@MainActor
final class Microphone {
    var onResult: ((String, Double, Double, Bool) -> Void)?
    var onError: ((Error) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onPickup: ((InputContrast.Pickup?) -> Void)?
    var onStatus: ((String) -> Void)?
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var routeObserver: NSObjectProtocol?

    func prepare() async throws {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
            throw DeskError.message("這台 Mac 不支援本機英文語音模型。需要 Apple silicon 與 macOS 26 或更新版本。")
        }
        let module = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        try await AssetInventory.reserve(locale: locale)
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            onStatus?("正在下載本機英文語音模型，首次使用可能需要幾分鐘…")
            try await installation.downloadAndInstall()
        }
        onStatus?("本機英文模型已就緒")
    }

    func start(offset: Double, inputUID: String?) async throws {
        guard engine == nil else { return }
        _ = try AudioInputs.resolve(inputUID)
        let authorized = await AVCaptureDevice.requestAccess(for: .audio)
        guard authorized else { throw DeskError.message("請在「系統設定 → 隱私權與安全性 → 麥克風」允許 \(AppBrand.name)。") }
        try await prepare()
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "en-US"), preset: .timeIndexedProgressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let selected = try AudioInputs.resolve(inputUID)
        if let selected {
            guard let unit = input.audioUnit else {
                throw DeskError.message("無法設定收音裝置。請重新開啟 App 後再試。")
            }
            try AudioInputs.configure(unit, for: selected)
        }
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: hardware),
              let converter = AVAudioConverter(from: hardware, to: format) else {
            throw DeskError.message("找不到可用的麥克風音訊格式，請檢查 Mac 的輸入裝置。")
        }
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(160))
        self.analyzer = analyzer; self.continuation = continuation; self.engine = engine
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard !Task.isCancelled else { break }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    self?.onResult?(text, offset + result.range.start.seconds,
                                    offset + CMTimeRangeGetEnd(result.range).seconds, result.isFinal)
                }
            } catch { if !Task.isCancelled { self?.onError?(error) } }
        }
        let relay = AudioRelay(converter: converter, format: format, continuation: continuation)
        relay.onOverflow = { [weak self] in Task { @MainActor in self?.onError?(DeskError.message("語音辨識跟不上收音速度，已暫停以避免遺漏。請關閉其他繁重程式後繼續。")) } }
        relay.onLevel = { [weak self] level in Task { @MainActor in self?.onLevel?(level) } }
        relay.onPickup = { [weak self] pickup in Task { @MainActor in self?.onPickup?(pickup) } }
        input.installTap(onBus: 0, bufferSize: 4096, format: hardware) { buffer, _ in relay.accept(buffer) }
        do {
            try await analyzer.start(inputSequence: stream)
            engine.prepare(); try engine.start()
            if let selected {
                guard let unit = input.audioUnit else {
                    throw DeskError.message("無法確認目前的收音裝置。請暫停後再試。")
                }
                try AudioInputs.verify(unit, for: selected)
            }
            let engineID = ObjectIdentifier(engine)
            routeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let current = self.engine, ObjectIdentifier(current) == engineID else { return }
                    self.onError?(DeskError.message("音訊裝置已變更，收音已暫停。請確認輸入裝置後繼續。"))
                }
            }
        } catch {
            await stop(); throw error
        }
    }

    func stop() async {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver); self.routeObserver = nil }
        engine?.stop(); engine?.inputNode.removeTap(onBus: 0); engine = nil
        continuation?.finish(); continuation = nil
        if let analyzer {
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            catch { onError?(error) }
        }
        await resultsTask?.value
        resultsTask = nil; analyzer = nil
    }
}

// AVAudioEngine invokes this only on its serial audio callback. Owned output buffers
// cross into the analyzer; borrowed microphone buffers never leave the callback.
private final class AudioRelay: @unchecked Sendable {
    let converter: AVAudioConverter
    let format: AVAudioFormat
    let continuation: AsyncStream<AnalyzerInput>.Continuation
    var onOverflow: (() -> Void)?
    var onLevel: ((Float) -> Void)?
    var onPickup: ((InputContrast.Pickup?) -> Void)?
    private var contrast = InputContrast()
    private var pickup: InputContrast.Pickup?
    private var reportedOverflow = false
    init(converter: AVAudioConverter, format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.converter = converter; self.format = format; self.continuation = continuation
    }
    func accept(_ buffer: AVAudioPCMBuffer) {
        if let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var power: Float = 0
            for i in 0..<Int(buffer.frameLength) { power += channel[i] * channel[i] }
            onLevel?(min(1, sqrt(power / Float(buffer.frameLength)) * 8))
            contrast.add(meanSquare: Double(power) / Double(buffer.frameLength),
                         seconds: Double(buffer.frameLength) / buffer.format.sampleRate)
            if contrast.pickup != pickup { pickup = contrast.pickup; onPickup?(pickup) }
        }
        let frames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { overflow(); return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied { inputStatus.pointee = .noDataNow; return nil }
            supplied = true; inputStatus.pointee = .haveData; return buffer
        }
        guard error == nil, status != .error else { overflow(); return }
        guard output.frameLength > 0 else { return }
        if case .dropped = continuation.yield(AnalyzerInput(buffer: output)) { overflow() }
    }
    private func overflow() { if !reportedOverflow { reportedOverflow = true; onOverflow?() } }
}
