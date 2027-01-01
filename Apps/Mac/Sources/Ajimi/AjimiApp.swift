import SwiftUI

@main
struct AjimiApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // 窓は AppDelegate が出す。リンクで起動したときは、先に小皿だけを出したいため
        Settings { SettingsView(model: delegate.model) }
            .commands { DeviceCommands(model: delegate.model) }
    }
}

private struct DeviceCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandMenu("端末") {
            Group {
                Button("ホーム") { model.screen?.pressHome() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("スクリーンショットを撮る") { model.screen?.takeScreenshot() }.keyboardShortcut("s")
                Button(model.screen?.isRecording == true ? "録画を止める" : "録画する") { model.screen?.toggleRecording() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
            }
            .disabled(model.screen == nil)
            Divider()
            Button("最新のビルドで開き直す") { model.reopen() }.keyboardShortcut("r").disabled(model.running == nil || model.isLaunching)
            Button("Xcode の画面で開く") { model.openInXcode() }.disabled(model.running == nil || model.isLaunching)
        }
    }
}
