import SwiftUI

struct SettingsView: View {
    @Bindable var model: PullRequestModel

    var body: some View {
        Form {
            Section("許可したサーバー") {
                if model.trustedServers.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                ForEach(model.trustedServers, id: \.self) { server in
                    LabeledContent(server) { Button("取り消す") { model.forget(server) } }
                }
            }
        }
        .formStyle(.grouped)
    }
}
