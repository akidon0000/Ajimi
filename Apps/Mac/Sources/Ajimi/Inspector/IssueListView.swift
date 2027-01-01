import AXSimCore
import SwiftUI

/// 監査の結果。重さごとにまとめ、押すとその要素にカーソルを移す。
struct IssueListView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                summary
                HStack(spacing: 8) {
                    Button {
                        Task { await model.runAudit(deep: true) }
                    } label: {
                        if model.isAuditing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Run Full Audit", systemImage: "checklist")
                        }
                    }
                    .help("Also hit-tests every element. Slower than the automatic audit (⇧⌘A).")
                    .disabled(model.session == nil || model.isAuditing)
                    dynamicTypeMenu
                    Spacer(minLength: 0)
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            if model.allIssues.isEmpty {
                ContentUnavailableView("No Issues Found", systemImage: "checkmark.seal", description: Text("The automatic checks found nothing on this screen. Still try the screen with VoiceOver and larger text."))
            } else {
                List(selection: Binding(get: { model.focusedID }, set: { model.focusedID = $0 })) {
                    ForEach(AuditIssue.Severity.allCases, id: \.self) { severity in
                        let issues = model.allIssues.filter { $0.severity == severity }
                        if !issues.isEmpty {
                            Section {
                                ForEach(issues) { issue in
                                    IssueRow(issue: issue, elementName: issue.elementID.flatMap { model.snapshot?.node(id: $0)?.displayName })
                                        .tag(issue.elementID)
                                }
                            } header: {
                                Label(severity.title, systemImage: severity.symbol)
                                    .foregroundStyle(Palette.color(for: severity))
                            }
                        }
                    }
                }
            }
        }
    }

    /// 文字を大きくして確かめる。押すと AX3、メニューから大きさを選べる。
    private var dynamicTypeMenu: some View {
        Menu {
            ForEach(ContentSizeCategory.allCases.filter(\.isLargerThanDefault), id: \.self) { size in
                Button(size.shortName) {
                    Task { await model.checkDynamicType(size: size) }
                }
            }
        } label: {
            if model.isCheckingDynamicType {
                ProgressView().controlSize(.small)
            } else {
                Label("Check Large Text", systemImage: "textformat.size.larger")
            }
        } primaryAction: {
            Task { await model.checkDynamicType(size: .accessibilityExtraLarge) }
        }
        .fixedSize()
        .help("Temporarily switches the simulator to a larger text size (AX3 by default) and finds text that does not grow, runs off the screen or overlaps.")
        .disabled(model.session == nil || model.isCheckingDynamicType)
    }

    private var summary: some View {
        HStack(spacing: 10) {
            ForEach(AuditIssue.Severity.allCases, id: \.self) { severity in
                let count = model.allIssues.count { $0.severity == severity }
                Label("\(count)", systemImage: severity.symbol)
                    .foregroundStyle(count > 0 ? Palette.color(for: severity) : .secondary)
                    .accessibilityLabel(Text("\(Text(severity.title)): \(count)"))
            }
        }
        .font(.callout.monospacedDigit())
    }
}

struct IssueRow: View {
    let issue: AuditIssue
    let elementName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(issue.title)
                .font(.body.weight(.semibold))
            if let elementName {
                Text(elementName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(issue.detail)
                .font(.callout)
            Text(issue.suggestion)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}

extension AuditIssue.Severity {
    var title: LocalizedStringKey {
        switch self {
        case .error: "Errors"
        case .warning: "Warnings"
        case .info: "Suggestions"
        }
    }

    var symbol: String {
        switch self {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "lightbulb.fill"
        }
    }
}
