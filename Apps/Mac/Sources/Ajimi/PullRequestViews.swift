import AjimiKit
import SwiftUI

/// 開く前の確認と、開けなかった理由を、窓の中央に重ねる
struct PullRequestOverlay: View {
    let model: PullRequestModel

    var body: some View {
        if let notice = model.notice {
            NoticeView(model: model, notice: notice)
                .padding(12)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
                .background(.regularMaterial, in: .rect(cornerRadius: 20))
                .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
                .padding(20)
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

private struct NoticeView: View {
    let model: PullRequestModel
    let notice: PullRequestModel.Notice

    var body: some View {
        switch notice {
        case let .confirming(request):
            let (title, subject, detail) = switch request {
            case let .server(link):
                ("このサーバーのアプリを開きますか？", link.server.absoluteString, "アプリは、この Mac の中で動きます。自分のチームのサーバーのときだけ許可してください。次からは聞きません。")
            case let .github(pullRequest):
                ("フォークからの PR を開きますか？", pullRequest.url.absoluteString, "リポジトリに書き込めない人が作ったアプリかもしれません。アプリは、この Mac の中で動きます。PR の中身を確かめてから開いてください。")
            }
            ContentUnavailableView {
                Label(title, systemImage: "questionmark.shield")
            } description: {
                VStack(spacing: 10) {
                    Text(subject).font(.body.monospaced()).foregroundStyle(.primary).textSelection(.enabled)
                    Text(detail)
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
                        Button("もう一度開く") { model.reopen(request) }.buttonStyle(.borderedProminent)
                    }
                }
                .fixedSize()
            }
        }
    }
}
