import AjimiKit
import SwiftUI

/// 開く前の確認と、開けなかった理由を、窓の中央に重ねる
struct PullRequestOverlay: View {
    let model: PullRequestModel

    var body: some View {
        if let notice = model.notice {
            NoticeView(model: model, notice: notice).background(veil)
        }
    }
}

/// 端末の画面に重ねる皿。後ろの様子が、うっすら見える
struct PullRequestPaneOverlay: View {
    let model: PullRequestModel
    let udid: String

    var body: some View {
        Group {
            if let launch = model.progress[udid] {
                GeometryReader { area in
                    LaunchView(launch: launch)
                        .frame(width: 260)
                        .scaleEffect(min(1, area.size.width / 280, area.size.height / 280))
                        .frame(width: area.size.width, height: area.size.height)
                }
                .background(veil)
                .transition(.opacity)
            } else if let message = model.failures[udid] {
                ContentUnavailableView {
                    Label("開けませんでした", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message).textSelection(.enabled)
                } actions: {
                    Button("閉じる") { model.dismissFailure(on: udid) }
                }
                .background(veil)
            }
        }
        .animation(.smooth(duration: 0.3), value: model.progress[udid] == nil)
    }
}

private var veil: Color { Color(nsColor: .windowBackgroundColor).opacity(0.72) }

/// サイドバーの下の、最近開いた PR
struct RecentPullRequests: View {
    let model: PullRequestModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("最近の PR")
                .font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.recents) { recent in
                        Button { model.openPage(server: recent.server, pullRequest: recent.pullRequest) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(recent.title.isEmpty ? "PR #\(recent.pullRequest)" : recent.title).font(.callout).lineLimit(1)
                                Text("#\(recent.pullRequest)").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("PR のページを開いて、最新のビルドを受け取る")
                    }
                }
            }
            .frame(maxHeight: 160)
        }
        .padding(8)
    }
}

private struct NoticeView: View {
    let model: PullRequestModel
    let notice: PullRequestModel.Notice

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
