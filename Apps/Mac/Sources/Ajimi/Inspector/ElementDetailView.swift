import AXSimCore
import SwiftUI

/// カーソルのある要素の属性。Accessibility Inspector の「Basic」「Actions」に近い。
struct ElementDetailView: View {
    let model: AppModel
    @State private var newValue = ""

    var body: some View {
        if let node = model.focusedNode {
            Form {
                Section("Speech") {
                    Text(model.utterance(for: node).fullText.isEmpty ? String(localized: "(silent)") : model.utterance(for: node).fullText)
                        .textSelection(.enabled)
                }
                Section("Basic") {
                    row("Label", node.label)
                    row("Value", node.value)
                    row("Hint", node.hint)
                    row("Placeholder", node.placeholder)
                    row("Traits", node.traits.names.isEmpty ? nil : node.traits.names.joined(separator: ", "))
                    row("Identifier", node.identifier)
                    row("Role", [node.role, node.subrole].compactMap(\.self).joined(separator: " / "))
                    row("Class", node.className)
                    row("Frame", String(format: "x %.1f  y %.1f  w %.1f  h %.1f", node.frame.minX, node.frame.minY, node.frame.width, node.frame.height))
                    row("Language", node.language)
                    if !node.isEnabled {
                        row("Enabled", String(localized: "No"))
                    }
                    if let level = node.headingLevel {
                        row("Heading Level", "\(level)")
                    }
                }
                if !node.customContent.isEmpty {
                    Section("Custom Content") {
                        ForEach(node.customContent, id: \.self) { content in
                            row(LocalizedStringKey(content.label), content.value)
                        }
                    }
                }
                if !node.userInputLabels.isEmpty {
                    Section("Input Labels (Voice Control)") {
                        Text(node.userInputLabels.joined(separator: ", "))
                    }
                }
                Section("Actions") {
                    FlowButtons(model: model, node: node)
                    if node.traits.contains(.textEntry) || node.role == "AXTextField" || node.role == "AXTextArea" {
                        HStack {
                            TextField("New value", text: $newValue)
                            Button("Set") { model.setValue(newValue, on: node) }
                                .disabled(newValue.isEmpty)
                        }
                    }
                }
                let issues = model.issues(for: node.id)
                if !issues.isEmpty {
                    Section("Issues") {
                        ForEach(issues) { issue in
                            IssueRow(issue: issue, elementName: nil)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No Element Selected", systemImage: "cursorarrow.click", description: Text("Click an element on the screen or move with the arrow keys."))
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) {
                Text(value)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

/// 要素が受け付けるアクションのボタン。
struct FlowButtons: View {
    let model: AppModel
    let node: AXNode

    var body: some View {
        let actions = ElementAction.allCases.filter { node.actions.contains($0.rawValue) || $0 == .press }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(actions, id: \.self) { action in
                Button(action.title) { model.perform(action, on: node) }
            }
        }
        .buttonStyle(.link)
    }
}

extension ElementAction {
    var title: LocalizedStringKey {
        switch self {
        case .press: "Activate (double-tap)"
        case .escape: "Back (two-finger scrub)"
        case .increment: "Increment (swipe up)"
        case .decrement: "Decrement (swipe down)"
        case .scrollDown: "Scroll down (three-finger swipe up)"
        case .scrollUp: "Scroll up (three-finger swipe down)"
        case .scrollLeft: "Scroll left"
        case .scrollRight: "Scroll right"
        case .scrollToVisible: "Scroll to visible"
        case .showMenu: "Show menu"
        }
    }
}

/// ツリーの全体。VoiceOver に止まらない入れ物（グループ）も見える。
struct TreeView: View {
    let model: AppModel

    var body: some View {
        if let root = model.snapshot?.root {
            List(selection: Binding(get: { model.focusedID }, set: { id in
                if let id, model.order?.index(of: id) != nil {
                    model.focusedID = id
                }
            })) {
                OutlineGroup([root], children: \.optionalChildren) { node in
                    HStack(spacing: 6) {
                        Text(node.role?.replacingOccurrences(of: "AX", with: "") ?? "?")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(node.displayName)
                            .lineLimit(1)
                        IssueBadge(issues: model.issues(for: node.id))
                    }
                    .tag(node.id)
                }
            }
        } else {
            ContentUnavailableView("No Tree", systemImage: "list.bullet.indent")
        }
    }
}

extension AXNode {
    var optionalChildren: [AXNode]? {
        children.isEmpty ? nil : children
    }
}
