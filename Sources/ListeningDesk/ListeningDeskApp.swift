import SwiftUI
import AppKit
import DeskCore

@main
struct ListeningDeskApp: App {
    @NSApplicationDelegateAdaptor(DeskDelegate.self) var delegate
    @StateObject private var model = DeskModel(
        preview: CommandLine.arguments.contains("--preview"),
        captionMode: CommandLine.arguments.contains("--legacy-captions") ? .legacy : .review
    )
    var body: some Scene {
        Window(AppBrand.name, id: "desk") {
            normalDesk
        }
        .defaultSize(width: 1280, height: 820)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新增場次") { model.newSession() }.keyboardShortcut("n").disabled(!model.canSwitch)
            }
        }
    }

    private var normalDesk: some View {
        DeskView(model: model, cloud: model.cloud, api: model.api)
            .frame(minWidth: 1000, minHeight: 680)
            .task {
                delegate.model = model
                model.launch()
            }
    }
}

@MainActor
final class DeskDelegate: NSObject, NSApplicationDelegate {
    weak var model: DeskModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.recording == .stopping { return .terminateCancel }
        Task { await model.shutdown(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
