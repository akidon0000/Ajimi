import SwiftUI

struct SettingsView: View {
    @Bindable var model: PullRequestModel

    var body: some View {
        Form {
            GitHubLoginSection(model: model)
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

private struct GitHubLoginSection: View {
    let model: PullRequestModel
    @State private var token = ""

    var body: some View {
        Section {
            switch model.account.login {
            case .token: LabeledContent("ログイン") { Button("ログアウト") { save("") } }
            case .gh: LabeledContent("ログイン", value: "この Mac の gh コマンドのログインを使っています")
            case .none: Text("ログインしていません").foregroundStyle(.secondary)
            }
            if model.account.login != .token {
                SecureField("アクセストークン", text: $token).onSubmit { save(token) }
                HStack {
                    Link("トークンを作る…", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                    Spacer()
                    Button("保存") { save(token) }.disabled(token.isEmpty)
                }
            }
        } header: {
            Text("GitHub")
        } footer: {
            Text("PR のアプリを受け取るのに使います。トークンには、対象のリポジトリの Actions と Pull requests の読み取りだけを許可してください。トークンはキーチェーンに保存します。")
        }
        .task { _ = await model.account.token() }
    }

    private func save(_ value: String) {
        token = ""
        Task {
            await model.account.save(value)
            await model.repositories.refresh()
        }
    }
}
