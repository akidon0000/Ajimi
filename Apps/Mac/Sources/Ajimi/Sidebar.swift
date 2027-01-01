import AjimiKit
import SwiftUI

/// 最近開いた PR
struct Sidebar: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(model.recents) { recent in
                    Row(recent: recent, isSelected: model.running.map { RecentPullRequest($0.request).id == recent.id } ?? false) {
                        model.openPage(server: recent.server, pullRequest: recent.pullRequest)
                    }
                }
            }
            .padding(10)
        }
        .frame(width: 210)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("最近の PR")
    }
}

private struct Row: View {
    let recent: RecentPullRequest
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recent.title.isEmpty ? "PR" : recent.title).lineLimit(2)
                Text(verbatim: "#\(recent.pullRequest)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(isSelected ? 0.12 : isHovered ? 0.05 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("最新のビルドで開く")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
