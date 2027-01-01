import AXSimCore
import SwiftUI

/// 要素の警告のしるし。押すと、その要素の警告の中身（何が、なぜ、どう直すか）を出す。
struct IssueBadge: View {
    let issues: [AuditIssue]
    @State private var isShowing = false

    var body: some View {
        if let worst = issues.map(\.severity).min() {
            Button {
                isShowing = true
            } label: {
                Image(systemName: worst == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.color(for: worst))
            }
            .buttonStyle(.borderless)
            .help("Show what this is about")
            .accessibilityLabel(Text("\(issues.count) issues"))
            .popover(isPresented: $isShowing, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(issues) { issue in
                        IssueRow(issue: issue, elementName: nil)
                    }
                }
                .padding(14)
                .frame(width: 320, alignment: .leading)
            }
        }
    }
}
