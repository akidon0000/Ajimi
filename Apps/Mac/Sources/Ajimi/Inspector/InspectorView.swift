import AXSimCore
import SwiftUI

/// 右側のインスペクター。普段の画面の確かめに使う「要素」と、警告の一覧、保存データ、設定の 4 つにまとめる（設定が一番左）。
struct InspectorView: View {
    let model: AppModel
    @State private var tab = Tab.settings
    @State private var elementView = ElementView.order

    enum Tab: String, CaseIterable, Identifiable {
        case settings
        case elements
        case issues
        case storage

        var id: String {
            rawValue
        }

        var title: LocalizedStringKey {
            switch self {
            case .elements: "Elements"
            case .issues: "Issues"
            case .storage: "Storage"
            case .settings: "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .elements: "list.bullet.indent"
            case .issues: "exclamationmark.triangle"
            case .storage: "externaldrive"
            case .settings: "switch.2"
            }
        }
    }

    /// 「要素」の中の見方。読み上げ順、ツリー、選んだ要素の属性。
    enum ElementView: String, CaseIterable, Identifiable {
        case order
        case tree
        case attributes

        var id: String {
            rawValue
        }

        var title: LocalizedStringKey {
            switch self {
            case .order: "Reading Order"
            case .tree: "Tree"
            case .attributes: "Attributes"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $tab) {
                ForEach(Tab.allCases) { tab in
                    Label(tab.title, systemImage: tab.symbol)
                        .tag(tab)
                        .help(Text(tab.title))
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .labelsHidden()
            .padding(10)
            if tab == .elements {
                Picker("Elements", selection: $elementView) {
                    ForEach(ElementView.allCases) { view in
                        Text(view.title).tag(view)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            Divider()
            Group {
                switch tab {
                case .elements:
                    switch elementView {
                    case .order: VoiceOverListView(model: model)
                    case .tree: TreeView(model: model)
                    case .attributes: ElementDetailView(model: model)
                    }
                case .issues: IssueListView(model: model)
                case .storage: StorageView(model: model)
                case .settings: SettingsPanel(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #if DEBUG
        .onAppear {
            DebugRemote.inspectorTab = select
        }
        #endif
    }

    /// デバッグの `tab` コマンドの名前（旧い 5 つの名前も受ける）を、新しい見方に対応づける。
    private func select(_ name: String) {
        switch name {
        case "voiceOver": (tab, elementView) = (.elements, .order)
        case "tree": (tab, elementView) = (.elements, .tree)
        case "element": (tab, elementView) = (.elements, .attributes)
        case "issues": tab = .issues
        case "storage": tab = .storage
        case "settings": tab = .settings
        default: break
        }
    }
}

/// VoiceOver の読み上げ順の一覧。スワイプで聞こえる内容を上から順に並べた台本になる。
struct VoiceOverListView: View {
    let model: AppModel

    var body: some View {
        if model.stops.isEmpty {
            ContentUnavailableView("No Elements", systemImage: "captions.bubble", description: Text("Nothing on screen is exposed to VoiceOver."))
        } else {
            ScrollViewReader { proxy in
                List(selection: Binding(get: { model.focusedID }, set: { model.focusedID = $0 })) {
                    Section {
                        ForEach(Array(model.stops.enumerated()), id: \.element.id) { index, node in
                            StopRow(index: index, node: node, utterance: model.utterance(for: node), issues: model.issues(for: node.id))
                                .tag(node.id)
                                .id(node.id)
                                .contextMenu {
                                    Button("Activate") { model.perform(.press, on: node) }
                                    Button("Copy Speech") { copy(model.utterance(for: node).fullText) }
                                }
                        }
                    } header: {
                        Text("\(model.stops.count) elements in swipe order")
                    }
                    if let unreachable = model.order?.unreachable, !unreachable.isEmpty {
                        Section("Not reachable by swiping") {
                            ForEach(unreachable) { node in
                                Text(node.displayName)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onChange(of: model.focusedID) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct StopRow: View {
    let index: Int
    let node: AXNode
    let utterance: Utterance
    let issues: [AuditIssue]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit().bold())
                .foregroundStyle(.white)
                .frame(minWidth: 22)
                .padding(.vertical, 2)
                .background(Capsule().fill(Palette.badge))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(utterance.mainText.isEmpty ? String(localized: "(silent)") : utterance.mainText)
                    .foregroundStyle(utterance.mainText.isEmpty ? .orange : .primary)
                if let hint = utterance.hintText {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            IssueBadge(issues: issues)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
