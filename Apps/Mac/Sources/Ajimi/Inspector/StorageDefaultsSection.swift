import AXSimCore
import SwiftUI

/// UserDefaults を、キーの一覧として出す。キーや値で検索でき、直近に変わった順などに並べ替えられる。
struct StorageDefaultsSection: View {
    @Bindable var model: AppModel
    @State private var query = ""
    @State private var order = DefaultsOrder.recentlyChanged

    enum DefaultsOrder: String, CaseIterable, Identifiable {
        case recentlyChanged
        case name
        case type

        var id: String {
            rawValue
        }

        var title: LocalizedStringKey {
            switch self {
            case .recentlyChanged: "Recently Changed"
            case .name: "Name"
            case .type: "Type"
            }
        }
    }

    /// 一覧の 1 行。ドメイン、キー、値、変わった時刻をまとめる。
    struct Entry: Identifiable {
        let id: String
        let domain: String
        let key: String
        let value: PlistValue
        let changedAt: Date?
    }

    var body: some View {
        Section {
            controls
            if entries.isEmpty {
                Text(model.storage.defaults.isEmpty ? "No preferences found" : "No matching keys")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                row(entry)
            }
        } header: {
            HStack {
                Text("UserDefaults")
                Text("\(entries.count)")
                    .foregroundStyle(.secondary)
                Spacer()
                sourceBadge
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search keys and values", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
            Picker("Sort", selection: $order) {
                ForEach(DefaultsOrder.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Sort keys")
        }
    }

    private func row(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.key)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                if let changedAt = entry.changedAt {
                    Text(changedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .help("When this value was seen to change")
                }
                Text(entry.value.typeName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if let children = entry.value.children {
                DisclosureGroup("\(children.count) items") {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        PlistRow(key: child.key, value: child.value)
                    }
                }
                .font(.callout)
            } else {
                Text(entry.value.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            if model.storage.defaults.count > 1 {
                Text(entry.domain)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private var sourceBadge: some View {
        let live = model.storage.defaults.first?.source == .live
        return Text(live ? "Live" : "File")
            .font(.caption)
            .padding(.horizontal, 6)
            .background(Capsule().fill(live ? Color.green.opacity(0.2) : Color.secondary.opacity(0.15)))
            .help(live ? "Read from the running app" : "Read from the plist file. Recent changes may not be written yet.")
    }

    private var entries: [Entry] {
        let udid = model.selectedDevice?.udid ?? ""
        let all = model.storage.defaults.flatMap { domain in
            domain.values.map { key, value in
                Entry(
                    id: "\(domain.name)|\(key)",
                    domain: domain.name,
                    key: key,
                    value: value,
                    changedAt: model.storage.valueHistory["\(udid)|\(domain.name)|\(key)"]?.changedAt
                )
            }
        }
        let matched = query.isEmpty ? all : all.filter(matches)
        switch order {
        case .recentlyChanged:
            return matched.sorted { lhs, rhs in
                let left = lhs.changedAt ?? .distantPast
                let right = rhs.changedAt ?? .distantPast
                if left != right {
                    return left > right
                }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
        case .name:
            return matched.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        case .type:
            return matched.sorted { lhs, rhs in
                if lhs.value.typeName != rhs.value.typeName {
                    return lhs.value.typeName < rhs.value.typeName
                }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
        }
    }

    private func matches(_ entry: Entry) -> Bool {
        entry.key.localizedCaseInsensitiveContains(query)
            || entry.domain.localizedCaseInsensitiveContains(query)
            || entry.value.summary.localizedCaseInsensitiveContains(query)
    }
}
