import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Picker("開く端末", selection: $model.preferredDevice) {
                Text("自動で選ぶ").tag(String?.none)
                ForEach(model.devices) { Text("\($0.name)（iOS \($0.osVersion)）").tag(String?.some($0.id)) }
            }
            Section("許可したサーバー") {
                if model.trustedServers.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                ForEach(model.trustedServers, id: \.self) { server in
                    LabeledContent(server) { Button("取り消す") { model.forget(server) } }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
