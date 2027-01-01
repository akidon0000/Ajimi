import AjimiKit
import SwiftUI

/// 左に最近の PR、中央に端末。端末の選択と操作は上にまとめる
struct ContentView: View {
    let model: AppModel
    @AppStorage("showsSidebar") private var showsSidebar = true

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar, !model.recents.isEmpty { Sidebar(model: model).transition(.move(edge: .leading)) }
            center
                .frame(minWidth: 340, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        }
        .animation(.snappy, value: showsSidebar)
        .animation(.smooth(duration: 0.3), value: model.launch == nil)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(model.launch?.title ?? model.running?.request.displayTitle ?? "Ajimi")
        .navigationSubtitle(model.launch == nil && model.screen?.touch == .preparing ? "操作の準備中" : "")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("一覧", systemImage: "sidebar.leading") { showsSidebar.toggle() }.help("最近の PR を出す、隠す").disabled(model.recents.isEmpty)
            }
            ToolbarItem { DeviceMenu(model: model) }
            ToolbarItemGroup { deviceButtons }
            ToolbarItem {
                Button("最新のビルドで開き直す", systemImage: "arrow.clockwise") { model.reopen() }
                    .help("最新のビルドで開き直す（⌘R）").disabled(model.running == nil || model.isLaunching)
            }
        }
    }

    @ViewBuilder private var deviceButtons: some View {
        let screen = model.launch == nil ? model.screen : nil
        let isRecording = screen?.isRecording == true
        Group {
            Button("ホーム", systemImage: "house") { screen?.pressHome() }
                .help("ホーム画面に戻る（⇧⌘H）").disabled(screen?.touch == .unavailable)
            Button("スクリーンショット", systemImage: "camera") { screen?.takeScreenshot() }.help("デスクトップに保存する（⌘S）")
            Button(isRecording ? "録画を止める" : "録画する", systemImage: isRecording ? "stop.circle.fill" : "record.circle") { screen?.toggleRecording() }
                .foregroundStyle(isRecording ? .red : .primary).help("デスクトップに保存する（⌥⌘R）")
        }
        .disabled(screen == nil)
    }

    @ViewBuilder private var center: some View {
        if let notice = model.notice {
            NoticeView(model: model, notice: notice)
        } else if let launch = model.launch {
            LaunchView(launch: launch).frame(maxWidth: 260).transition(.opacity)
        } else if let screen = model.screen, let device = model.running?.device {
            DeviceView(screen: screen, device: device).transition(.opacity)
        } else if let running = model.running {
            ContentUnavailableView {
                Label("\(running.device.name) で動いています", systemImage: "macwindow.on.rectangle")
            } description: {
                Text("この窓には画面を出せなかったので、Xcode の画面で開きました。")
            } actions: { Button("Xcode の画面を前に出す") { model.openInXcode() } }
        } else {
            empty
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label { Text("PR から味見できます") } icon: { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72) }
        } description: {
            Text("GitHub の PR に付く「Mac アプリで味見」を押すと、ビルド済みのアプリがここで動きます。")
        }
    }
}

/// 開く端末を選ぶ。アプリを開いていれば、その端末で開き直す
private struct DeviceMenu: View {
    let model: AppModel

    var body: some View {
        let selected = model.running?.device.id ?? model.preferredDevice
        Menu {
            if let error = model.devicesError { Text(error) }
            ForEach(model.devices) { device in
                Toggle(isOn: Binding { device.id == selected } set: { _ in model.select(device) }) {
                    Text(device.name)
                    Text("iOS \(device.osVersion)")
                }
            }
        } label: {
            Text(model.devices.first { $0.id == selected }?.name ?? "端末を選ぶ")
        }
        .help("アプリを開く端末を選ぶ")
        .disabled(model.isLaunching)
    }
}

private struct NoticeView: View {
    let model: AppModel
    let notice: AppModel.Notice

    var body: some View {
        switch notice {
        case let .confirming(request):
            ContentUnavailableView {
                Label("このサーバーのアプリを開きますか？", systemImage: "questionmark.shield")
            } description: {
                VStack(spacing: 10) {
                    Text(request.server.absoluteString).font(.body.monospaced()).foregroundStyle(.primary).textSelection(.enabled)
                    Text("アプリは、この Mac の中で動きます。自分のチームのサーバーのときだけ許可してください。次からは聞きません。")
                }
            } actions: {
                HStack {
                    Button("やめる", role: .cancel) { model.dismissNotice() }.keyboardShortcut(.defaultAction)
                    Button("許可して開く") { model.trust(request) }
                }
                .fixedSize()
            }
        case let .failed(request, message):
            ContentUnavailableView {
                Label("開けませんでした", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message).textSelection(.enabled)
            } actions: {
                HStack {
                    Button("閉じる") { model.dismissNotice() }
                    if let request {
                        Button("もう一度開く") { model.openPage(server: request.server, pullRequest: request.pullRequest) }.buttonStyle(.borderedProminent)
                    }
                }
                .fixedSize()
            }
        }
    }
}
