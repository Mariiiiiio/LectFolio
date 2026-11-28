import AVFoundation
import DeskCore
import SwiftUI

/// Shown once before first use. Page one covers what leaves the Mac, the AI accuracy notice, and the 18+ age the
/// providers' terms require. Page two installs what the first class would otherwise wait for.
struct Onboarding: View {
    @ObservedObject var model: DeskModel
    /// `true` when the student wants to add an AI key next.
    let finish: (_ openSettings: Bool) -> Void
    @State private var adult = false
    @State private var preparing: Bool
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)

    init(model: DeskModel, startOnSetup: Bool = false, finish: @escaping (_ openSettings: Bool) -> Void) {
        self.model = model
        self.finish = finish
        _preparing = State(initialValue: startOnSetup)
    }

    var body: some View {
        Group { if preparing { setup } else { notice } }
            .padding(30)
            .frame(width: 540)
            .foregroundStyle(Ink.navy)
            .interactiveDismissDisabled()
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("歡迎使用 \(AppBrand.name)").font(.title.bold())
            Text("上課跟得上英文，課後帶走繁中筆記。開始前請先看完以下幾點。").foregroundStyle(Ink.muted)
            point("waveform", "聲音留在這台 Mac",
                  "英文語音在 Mac 上轉成逐字稿，翻譯可在本機完成。不保存、不上傳錄音。")
            point("paperplane", "AI 功能會送出文字",
                  "定期摘要、最終整理與課堂提問會把逐字稿文字直接送到你選的 AI 供應商，費用由你的供應商帳戶支付。")
            point("exclamationmark.bubble", "AI 內容可能有誤",
                  "翻譯、筆記與回答由 AI 產生，可能不正確或不完整。重要內容請對照逐字稿與課程資料。")
            point("person.2", "尊重課堂上的其他人",
                  "轉錄課堂前，請遵守學校規定，並在需要時取得老師與同學的同意。")
            Divider()
            Toggle("我已年滿 18 歲", isOn: $adult).toggleStyle(.checkbox)
            Text("Anthropic 與 Google 的使用條款要求 18 歲以上才能使用其 AI 服務。")
                .font(.caption).foregroundStyle(Ink.muted)
            HStack {
                Spacer()
                Button("下一步") { preparing = true }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!adult)
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("上課前先準備好").font(.title.bold())
            Text("以下項目第一次開始聆聽時也會自動準備，但可能要等幾分鐘。先在這裡完成，上課就能直接開始。")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            step("1", "英文語音模型", "由 Apple 下載到這台 Mac，用來把英文轉成逐字稿。") {
                HStack(spacing: 8) {
                    Button("下載語音模型") { Task { await model.prepareModel() } }
                        .disabled(model.recording == .preparing || model.isPreview)
                    if model.recording == .preparing { ProgressView().controlSize(.small) }
                    Text(model.status).font(.caption).foregroundStyle(Ink.muted)
                }
            }
            step("2", "繁中翻譯資產", "Apple 的本機翻譯。沒有下載時，仍會顯示英文逐字稿。") {
                CaptionAssetStatus(translator: model.localCaptions, ready: model.localAssetsUpdated,
                                   retry: model.checkCaptionAssets)
            }
            step("3", "麥克風權限", "允許後才能收音。之後可在「系統設定 → 隱私權與安全性 → 麥克風」更改。") {
                HStack(spacing: 8) {
                    switch microphone {
                    case .authorized:
                        Label("已允許", systemImage: "checkmark.circle").font(.caption)
                    case .notDetermined:
                        Button("允許麥克風") {
                            Task {
                                _ = await AVCaptureDevice.requestAccess(for: .audio)
                                microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                            }
                        }.disabled(model.isPreview)
                    default:
                        Text("未允許，請到系統設定開啟").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            step("4", "AI 功能（可稍後）", "定期摘要、最終整理與課堂提問需要 Claude 或 Gemini 的 API key，可在「模型與帳號」輸入。") {
                EmptyView()
            }
            HStack {
                Button("上一步") { preparing = false }
                Spacer()
                Button("稍後再設定 AI") { finish(false) }
                Button("輸入 API key") { finish(true) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Ink.teal).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: String, _ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.headline.monospacedDigit()).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Ink.teal))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
    }
}
