import AXSimCore
import SwiftUI

@main
struct AjimiApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() { DeveloperDirectory.activate() }

    var body: some Scene {
        // 窓は AppDelegate が出す。リンクで起動したときは、先に小皿だけを出したいため
        Settings { AppSettingsView(pullRequests: delegate.model) }
            .commands {
                CommandGroup(replacing: .newItem) {}
                VoiceOverCommands(windows: delegate.windows)
                DeviceCommands(windows: delegate.windows)
                PullRequestCommands(model: delegate.model)
            }
    }
}

private struct PullRequestCommands: Commands {
    let model: PullRequestModel

    var body: some Commands {
        CommandMenu("PR") {
            Button("最新のビルドで開き直す") { model.reopen() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.running == nil || model.isLaunching)
        }
    }
}
