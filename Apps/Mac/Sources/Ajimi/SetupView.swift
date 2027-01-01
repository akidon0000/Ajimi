import AjimiKit
import AXSimCore
import SwiftUI

/// Xcode や iOS の Simulator が無い Mac で、入れてよいかを聞いて案内する
@MainActor @Observable
final class SetupModel {
    var need: SetupNeed?
    private(set) var isWorking = false
    private(set) var error: String?
    @ObservationIgnored private var hasStarted = false
    /// 起動したときに Xcode が無かった。あとから入れても、読み込み直すまで Simulator とつながらない
    @ObservationIgnored private var startedWithoutXcode = false

    private static var hasXcode: Bool { (try? DeveloperDirectory.resolve()) != nil }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        startedWithoutXcode = !Self.hasXcode
        Task {
            await check()
            // App Store や Xcode で作業して戻ってきたら、自動で次へ進む
            while need != nil {
                try? await Task.sleep(for: .seconds(5))
                if !isWorking { await check() }
            }
        }
    }

    func check() async {
        DeveloperDirectory.activate()
        need = await SetupCheck().need(hasXcode: Self.hasXcode)
        if need == nil, startedWithoutXcode { relaunch() }
    }

    func dismiss() { need = nil }

    func openAppStore() { NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/id497799835")!) }

    func openXcode() {
        // …/Xcode.app/Contents/Developer から、アプリの場所に直す
        guard let developer = try? DeveloperDirectory.resolve() else { return }
        NSWorkspace.shared.open(URL(filePath: developer).deletingLastPathComponent().deletingLastPathComponent())
    }

    func install(_ need: SetupNeed) {
        isWorking = true
        error = nil
        Task {
            do {
                switch need {
                case .iOS: try await SetupCheck().installIOS()
                case let .device(type, runtime): try await SetupCheck().createDevice(type: type, runtime: runtime)
                case .xcode, .openXcode: break
                }
            } catch { self.error = error.localizedDescription }
            isWorking = false
            await check()
        }
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }
}

struct SetupOverlay: View {
    let model: SetupModel

    var body: some View {
        if let need = model.need {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                content(need).frame(maxWidth: 440).padding(20)
            }
        }
    }

    private func content(_ need: SetupNeed) -> some View {
        ContentUnavailableView {
            Label(title(need), systemImage: symbol(need))
        } description: {
            VStack(spacing: 10) {
                Text(detail(need))
                if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                if case let .openXcode(reason) = need { Text(reason).font(.caption.monospaced()).textSelection(.enabled) }
            }
        } actions: {
            if model.isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("入れています。終わるまで、Ajimi を開いたままにしてください。").foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Button("あとで", role: .cancel) { model.dismiss() }
                    switch need {
                    case .xcode: Button("App Store で入手") { model.openAppStore() }.keyboardShortcut(.defaultAction)
                    case .openXcode: Button("Xcode を開く") { model.openXcode() }.keyboardShortcut(.defaultAction)
                    case .iOS: Button("インストール") { model.install(need) }.keyboardShortcut(.defaultAction)
                    case .device: Button("iPhone を作る") { model.install(need) }.keyboardShortcut(.defaultAction)
                    }
                }
                .fixedSize()
            }
        }
    }

    private func title(_ need: SetupNeed) -> String {
        switch need {
        case .xcode: "Xcode をインストールしますか？"
        case .openXcode: "Xcode を一度開いてください"
        case .iOS: "iOS の Simulator をインストールしますか？"
        case .device: "Simulator の iPhone を作りますか？"
        }
    }

    private func detail(_ need: SetupNeed) -> String {
        switch need {
        case .xcode: "Ajimi は、Xcode に入っている Simulator でアプリを動かします。Xcode は Apple が無料で配っていて、十数 GB の空きが要ります。入ると、自動で次へ進みます。"
        case .openXcode: "ライセンスに同意し、追加の部品を入れると使えるようになります。終わると、自動で次へ進みます。"
        case .iOS: "アプリを動かす iPhone の OS です。Apple から数 GB をダウンロードします。"
        case .device: "使える iPhone がまだ 1 台もありません。"
        }
    }

    private func symbol(_ need: SetupNeed) -> String {
        switch need {
        case .xcode, .openXcode: "hammer"
        case .iOS: "arrow.down.circle"
        case .device: "iphone"
        }
    }
}
