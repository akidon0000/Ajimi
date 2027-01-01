import AXSimCore
import SwiftUI

/// 画面の上の 1 行。どのアプリの、どのブランチのビルドを見ているか。押すと詳しく出す
struct AppInfoBar: View {
    static let visibilityKey = "showsAppInfo"

    let model: AppModel
    let builds: InstalledBuilds
    @AppStorage(Self.visibilityKey) private var isVisible = true
    @State private var showsDetail = false

    var body: some View {
        if isVisible {
            ZStack {
                if let app = model.appInfo, let udid = model.selectedDevice?.udid {
                    let source = AppSource(app: app, origin: builds.origin(of: app, on: udid))
                    Button { showsDetail = true } label: { summary(source) }
                        .buttonStyle(.plain)
                        .help("アプリとビルドの詳しい情報")
                        .popover(isPresented: $showsDetail, arrowEdge: .bottom) { AppInfoDetail(source: source) }
                        .contextMenu {
                            Button("コピー") { source.copy() }
                            Button("この表示を隠す") { isVisible = false }
                        }
                }
            }
            // アプリが変わるたびに画面の大きさが動かないよう、何も無いときも高さを取っておく
            .frame(height: 24)
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
    }

    /// 幅が足りないときは、コミット、版の順に省く
    private func summary(_ source: AppSource) -> some View {
        ViewThatFits(in: .horizontal) {
            line(source, showsVersion: true, showsCommit: true)
            line(source, showsVersion: true, showsCommit: false)
            line(source, showsVersion: false, showsCommit: false)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Color.primary.opacity(0.08), in: .capsule)
        .contentShape(.capsule)
        .accessibilityElement(children: .combine)
    }

    private func line(_ source: AppSource, showsVersion: Bool, showsCommit: Bool) -> some View {
        HStack(spacing: 8) {
            Text(source.app.name).fontWeight(.medium)
            if showsVersion, let version = source.app.versionText { Text(version).foregroundStyle(.secondary) }
            if let number = source.origin?.pullRequest { Text(verbatim: "#\(number)").foregroundStyle(.secondary) }
            if let branch = source.branch {
                Label(branch, systemImage: "arrow.triangle.branch").labelStyle(BranchLabelStyle()).truncationMode(.middle)
            } else if let builtAt = source.app.builtAt {
                Text("\(builtAt.formatted(date: .numeric, time: .shortened)) のビルド").foregroundStyle(.secondary)
            }
            if showsCommit, let commit = source.shortCommit { Text(commit).monospaced().foregroundStyle(.secondary) }
        }
        .lineLimit(1)
    }
}

private struct BranchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// 画面に出すための、アプリとその出どころ
struct AppSource {
    let app: AppBuildInfo
    let origin: BuildOrigin?

    /// Ajimi が入れたものなら、その記録を使う。無ければ、アプリが自分で書いているもの
    var branch: String? { origin?.branch ?? app.branch }
    var commit: String? { origin?.commit ?? app.commit }
    var shortCommit: String? { commit.map { String($0.prefix(7)) } }

    var rows: [(title: String, value: String)] {
        [
            ("アプリ", app.name),
            ("バージョン", app.versionText),
            ("PR", origin.map { "#\($0.pullRequest) \($0.title)" }),
            ("ブランチ", branch),
            ("コミット", shortCommit),
            ("ビルド", app.builtAt?.formatted(date: .numeric, time: .shortened)),
            ("バンドル ID", app.bundleID),
            ("対応する iOS", app.minimumOS.map { "\($0) 以降" })
        ].compactMap { row in row.1.map { (row.0, $0) } }
    }

    @MainActor func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rows.map { "\($0.title): \($0.value)" }.joined(separator: "\n"), forType: .string)
    }
}

private struct AppInfoDetail: View {
    let source: AppSource

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(source.rows, id: \.title) { row in
                    GridRow {
                        Text(row.title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        Text(row.value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if source.branch == nil {
                Text("Ajimi の外で入れたアプリなので、ブランチは分かりません。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let url = source.origin?.url { Button("PR を開く") { NSWorkspace.shared.open(url) } }
                Button("コピー") { source.copy() }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }
}
