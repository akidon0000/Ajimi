import AjimiKit
import SwiftUI

/// サイドバーの下の、開いている PR。リポジトリごとに並べ、見出しを押すと畳める
struct PullRequestList: View {
    let model: PullRequestModel
    @AppStorage("showsPullRequests") private var isExpanded = true
    @State private var isAdding = false

    private var list: RepositoryList { model.repositories }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                if list.repositories.isEmpty {
                    Button("リポジトリを追加…") { isAdding = true }
                        .controlSize(.small)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .help("GitHub で開いている PR のアプリを、ここから開けるようにする")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(list.repositories) { RepositorySection(model: model, repository: $0) }
                        }
                    }
                    .frame(maxHeight: 240)
                }
            }
        }
        .padding(8)
        .animation(.snappy(duration: 0.2), value: isExpanded)
        .task { list.watch() }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Button { isExpanded.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text("開いている PR").font(.caption).fontWeight(.medium)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .help(isExpanded ? "畳む" : "広げる")
            .accessibilityValue(isExpanded ? "広がっています" : "畳んでいます")
            if isExpanded {
                Button { Task { await list.refresh() } } label: { Image(systemName: "arrow.clockwise").frame(width: 20, height: 20).contentShape(.rect) }
                    .disabled(list.isLoading || list.repositories.isEmpty)
                    .help("GitHub から読み直す").accessibilityLabel("PR を読み直す")
                Button { isAdding = true } label: { Image(systemName: "plus").frame(width: 20, height: 20).contentShape(.rect) }
                    .help("リポジトリを追加").accessibilityLabel("リポジトリを追加")
                    .popover(isPresented: $isAdding, arrowEdge: .trailing) { AddRepositoryView(list: list) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.bottom, 4)
    }
}

private struct RepositorySection: View {
    let model: PullRequestModel
    let repository: Repository

    var body: some View {
        let list = model.repositories
        VStack(alignment: .leading, spacing: 1) {
            Label(repository.name, systemImage: "book.closed")
                .font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .help(repository.name)
                .contextMenu {
                    Button("GitHub で開く") { NSWorkspace.shared.open(repository.url) }
                    Divider()
                    Button("一覧から外す") { list.remove(repository) }
                }
            if let error = list.errors[repository.id] {
                Text(error).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).textSelection(.enabled)
            } else if let pullRequests = list.pullRequests[repository.id] {
                if pullRequests.isEmpty {
                    Text("開いている PR はありません").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                } else if pullRequests.allSatisfy({ $0.build == nil }) {
                    SetUpBuildsHint().padding(.horizontal, 8)
                }
                ForEach(pullRequests) { PullRequestRow(model: model, pullRequest: $0) }
            } else {
                Text("読み込んでいます…").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            }
        }
    }
}

private struct PullRequestRow: View {
    let model: PullRequestModel
    let pullRequest: GitHubPullRequest
    @State private var isHovered = false

    var body: some View {
        let isRunning = model.isRunning(pullRequest)
        Button { model.select(pullRequest) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(pullRequest.title).font(.callout).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .opacity(pullRequest.build == nil ? 0.5 : 1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(isRunning ? 0.12 : (isHovered && pullRequest.build != nil ? 0.05 : 0)), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(pullRequest.build == nil)
        .onHover { isHovered = $0 }
        .help(pullRequest.build == nil ? "GitHub Actions のビルドが終わると開けます" : "\(pullRequest.title)\n開いている端末すべてに、このアプリを入れる")
        .accessibilityAddTraits(isRunning ? .isSelected : [])
        .contextMenu { Button("GitHub で開く") { NSWorkspace.shared.open(pullRequest.url) } }
    }

    private var detail: String {
        let state = pullRequest.build == nil ? " · ビルドがまだありません" : (pullRequest.isBuildLatest ? "" : " · 前のコミットのビルド")
        return "#\(pullRequest.number)\(pullRequest.isFork ? " · フォーク" : "")\(state)"
    }
}

/// ビルドが 1 つも無いリポジトリに、用意のしかたを案内する
private struct SetUpBuildsHint: View {
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("アプリのビルドがありません。下のファイルを .github/workflows/ajimi.yml に置くと、PR ごとに作られます。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(isCopied ? "コピーしました" : "ファイルの中身をコピー") {
                guard let url = Bundle.main.url(forResource: "ajimi-workflow", withExtension: "yml"), let text = try? String(contentsOf: url, encoding: .utf8) else { return }
                NSPasteboard.general.clearContents()
                isCopied = NSPasteboard.general.setString(text, forType: .string)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

private struct AddRepositoryView: View {
    let list: RepositoryList
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let repository = Repository(text)
        VStack(alignment: .leading, spacing: 10) {
            Text("リポジトリを追加").font(.headline)
            TextField("owner/name か、GitHub の URL", text: $text).textFieldStyle(.roundedBorder).onSubmit(add)
            Text("PR のアプリは、この Mac の中で動きます。信頼できるリポジトリだけを足してください。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                Button("追加", action: add).keyboardShortcut(.defaultAction).disabled(repository == nil)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func add() {
        guard let repository = Repository(text) else { return }
        list.add(repository)
        dismiss()
    }
}
