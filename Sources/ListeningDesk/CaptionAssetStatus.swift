import SwiftUI
import Translation

struct CaptionAssetStatus: View {
    @ObservedObject var translator: LocalCaptionTranslator
    let ready: () -> Void
    let retry: () async -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(translator.state.label).font(.caption)
            if translator.state == .downloadable {
                Button("準備語言資產") { translator.requestDownload() }
            } else if translator.state == .failed || translator.state == .unavailable {
                Button("重新檢查") { Task { await retry() } }
            }
        }
        .help(translator.failure ?? "")
        .task(id: translator.state == .preparing) {
            while translator.state == .preparing && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled else { return }
                await translator.check()
                if translator.state == .ready { ready() }
            }
        }
        .translationTask(translator.download) { session in
            await translator.prepare(using: session)
            ready()
        }
    }
}
