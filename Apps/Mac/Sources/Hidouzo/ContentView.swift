import HidouzoKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        if case let .done(request, device) = model.state, let screen = model.screen {
            DeviceView(model: model, screen: screen, request: request, device: device)
        } else {
            status
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 20) {
            content.frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            Divider()
            footer
        }
        .padding(24)
        .frame(width: 440)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .idle:
            VStack(alignment: .leading, spacing: 8) {
                Text("PR のページから開いてください").font(.title2.bold())
                Text("GitHub の PR に付く「手元の Simulator で開く」を押すと、ビルド済みのアプリがこの Mac の Simulator で動きます。")
                    .foregroundStyle(.secondary)
            }
        case let .confirming(request):
            VStack(alignment: .leading, spacing: 12) {
                Text("このサーバーのアプリを開きますか？").font(.title2.bold())
                Text(request.server.absoluteString).font(.body.monospaced()).textSelection(.enabled)
                Text("Simulator で動くアプリは、この Mac の中で動きます。自分のチームのサーバーのときだけ許可してください。次からは聞きません。")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("許可して開く") { model.trust(request) }
                    Button("やめる", role: .cancel) { model.cancel() }.keyboardShortcut(.defaultAction)
                }
            }
        case let .working(request, current):
            VStack(alignment: .leading, spacing: 14) {
                heading(request)
                ForEach(Step.allCases, id: \.self) { step in
                    HStack(spacing: 10) {
                        Group {
                            if step.rawValue < current.rawValue {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if step == current {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "circle").foregroundStyle(.tertiary)
                            }
                        }
                        .frame(width: 18)
                        Text(step.title).foregroundStyle(step.rawValue > current.rawValue ? .secondary : .primary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(step.rawValue < current.rawValue ? "完了" : step == current ? "実行中" : "これから")
                }
            }
        case let .done(request, device):
            VStack(alignment: .leading, spacing: 12) {
                heading(request)
                Label("\(device.name)（iOS \(device.osVersion)）で開きました", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("最新のビルドで開き直す") { model.openPage(request) }
            }
        case let .failed(request, message):
            VStack(alignment: .leading, spacing: 12) {
                Text("開けませんでした").font(.title2.bold())
                Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let request { Button("PR のページから開き直す") { model.openPage(request) } }
            }
        }
    }

    private func heading(_ request: OpenRequest) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("PR #\(String(request.pullRequest))").font(.callout).foregroundStyle(.secondary)
            Text(request.title.isEmpty ? "アプリを開く" : request.title).font(.title2.bold()).lineLimit(2)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.devicesError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Picker("開く端末", selection: $model.preferredDevice) {
                    Text("自動で選ぶ").tag(String?.none)
                    ForEach(model.devices) { Text("\($0.name)（iOS \($0.osVersion)）").tag(String?.some($0.id)) }
                }
            }
            if !model.trustedServers.isEmpty {
                Menu("許可したサーバー") {
                    ForEach(model.trustedServers, id: \.self) { server in
                        Button("\(server) の許可を取り消す") { model.forget(server) }
                    }
                }
                .fixedSize()
            }
        }
    }
}
