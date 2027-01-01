import AXSimCore
import SwiftUI

/// 1 つの窓。端末ごとに状態（AppModel）を持つ。
struct SimulatorWindow: View {
    let group: PaneGroup
    @Environment(PullRequestModel.self) private var pullRequests

    var body: some View {
        ContentView(group: group)
            .onChange(of: group.panes.compactMap(\.selectedDevice?.udid)) { pullRequests.sync() }
            .frame(minHeight: 480)
            .onDisappear { group.stopAll() }
    }
}

/// メニューとキーボードショートカット。VoiceOver の VO キー（Control + Option）に合わせている。
struct VoiceOverCommands: Commands {
    let windows: WindowStore
    private var model: AppModel? { windows.front?.active }

    var body: some Commands {
        CommandMenu("VoiceOver") {
            Group {
                Button("Next Element") { model?.moveNext() }
                    .keyboardShortcut(.rightArrow, modifiers: [.control, .option])
                Button("Previous Element") { model?.movePrevious() }
                    .keyboardShortcut(.leftArrow, modifiers: [.control, .option])
                Button("First Element") { model?.moveFirst() }
                    .keyboardShortcut(.upArrow, modifiers: [.control, .option, .command])
                Button("Last Element") { model?.moveLast() }
                    .keyboardShortcut(.downArrow, modifiers: [.control, .option, .command])
                Divider()
                Button("Activate (Double-Tap)") { model?.activateFocused() }
                    .keyboardShortcut(.space, modifiers: [.control, .option])
                Button("Back (Two-Finger Scrub)") { model?.escape() }
                    .keyboardShortcut(.delete, modifiers: [.control, .option])
                Button("Increment") { model?.adjust(up: true) }
                    .keyboardShortcut(.upArrow, modifiers: [.control, .option])
                Button("Decrement") { model?.adjust(up: false) }
                    .keyboardShortcut(.downArrow, modifiers: [.control, .option])
                Divider()
                Button("Refresh Tree") { Task { await model?.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Run Full Audit") { Task { await model?.runAudit(deep: true) } }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }
            .disabled(model == nil)
        }
    }
}

/// 端末のボタンと撮影。シミュレーター.app のメニューに近いショートカットにしている。
struct DeviceCommands: Commands {
    let windows: WindowStore
    @AppStorage(AppInfoBar.visibilityKey) private var showsAppInfo = true
    private var model: AppModel? { windows.front?.active }

    var body: some Commands {
        CommandMenu("Device") {
            Group {
                Button("Home") { model?.press(.home) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Lock") { model?.press(.lock) }
                    .keyboardShortcut("l", modifiers: .command)
                Button("Volume Up") { model?.stepVolume(by: 1) }
                Button("Volume Down") { model?.stepVolume(by: -1) }
                Divider()
                Button("Screenshot") { Task { await model?.takeScreenshot() } }
                    .keyboardShortcut("s", modifiers: .command)
                Button(model?.isRecording == true ? "Stop Recording" : "Record Screen") { Task { await model?.toggleRecording() } }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                Divider()
                Button("Larger Text") { Task { await model?.stepContentSize(by: 1) } }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Smaller Text") { Task { await model?.stepContentSize(by: -1) } }
                    .keyboardShortcut("-", modifiers: .command)
            }
            .disabled(model == nil)
            Divider()
            Toggle("アプリとビルドの情報を表示", isOn: $showsAppInfo)
        }
    }
}

extension AgentDump.ViewControllerInfo {
    /// モジュール名を外した短いクラス名（SwiftUI.NavigationStackHostingController<SwiftUI.AnyView> → NavigationStackHostingController<AnyView>）。
    var shortClassName: String {
        readableClassName.replacingOccurrences(of: #"\b[A-Za-z_][A-Za-z0-9_]*\."#, with: "", options: .regularExpression)
    }
}
