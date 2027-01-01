import AXSimCore
import SwiftUI

/// アプリのデータベース。SwiftData と Core Data は実体の名前で、Realm はエージェントから読んだ中身を出す。
struct DatabaseSection: View {
    let model: AppModel

    var body: some View {
        Section {
            if model.storage.databases.isEmpty {
                Text("No databases found").foregroundStyle(.secondary)
            }
            ForEach(model.storage.databases) { file in
                if file.kind == .realm {
                    RealmFileRow(file: file, realm: model.storage.realm)
                } else {
                    SQLiteFileRow(model: model, file: file)
                }
            }
        } header: {
            Text("Databases")
        } footer: {
            Text("SwiftData, Core Data and SQLite files are copied before reading, so the running app is not affected.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct SQLiteFileRow: View {
    let model: AppModel
    let file: DatabaseReader.File
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            if let tables = model.storage.tables[file.path] {
                if tables.isEmpty {
                    Text("Empty").foregroundStyle(.secondary)
                }
                ForEach(tables) { table in
                    TableRow(table: table, kind: file.kind)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        } label: {
            FileLabel(file: file)
        }
        .onChange(of: isExpanded) { _, expanded in
            if expanded {
                Task { await model.loadTables(of: file) }
            }
        }
    }
}

struct TableRow: View {
    let table: DatabaseReader.Table
    let kind: DatabaseReader.Kind

    var body: some View {
        DisclosureGroup {
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                DisclosureGroup {
                    ForEach(Array(zip(table.columns, row).enumerated()), id: \.offset) { _, pair in
                        LabeledContent(pair.0) {
                            Text(CoreDataValue.describe(pair.1, column: pair.0, kind: kind))
                                .textSelection(.enabled)
                                .lineLimit(3)
                        }
                        .font(.callout)
                    }
                } label: {
                    Text("Row \(index + 1)").font(.callout.monospacedDigit())
                }
            }
            if table.rowCount > table.rows.count {
                Text("Showing the first \(table.rows.count) of \(table.rowCount) rows")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            HStack {
                Text(table.name).font(.callout.weight(.medium))
                if table.name != table.tableName {
                    Text(table.tableName).font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
                Spacer()
                Text("\(table.rowCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

struct RealmFileRow: View {
    let file: DatabaseReader.File
    let realm: AgentDump.RealmContents?

    var body: some View {
        DisclosureGroup {
            if let realm {
                if let error = realm.error {
                    Text(error).foregroundStyle(.secondary)
                }
                ForEach(realm.classes) { realmClass in
                    DisclosureGroup {
                        ForEach(Array(realmClass.rows.enumerated()), id: \.offset) { index, row in
                            PlistRow(key: String(localized: "Object \(index + 1)"), value: row)
                        }
                    } label: {
                        HStack {
                            Text(realmClass.name).font(.callout.weight(.medium))
                            Spacer()
                            Text("\(realmClass.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Text("Realm files are read from inside the app. Launch the app with the inspector agent, then reload.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } label: {
            FileLabel(file: file)
        }
    }
}

struct FileLabel: View {
    let file: DatabaseReader.File

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(file.relativePath).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            Text("\(kindName) · \(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var kindName: String {
        switch file.kind {
        case .coreData: "SwiftData / Core Data"
        case .sqlite: "SQLite"
        case .realm: "Realm"
        }
    }
}

/// Core Data の日時は 2001 年からの秒数で入っているので、列の名前から日時らしいものを読める形にする。
enum CoreDataValue {
    static func describe(_ value: String, column: String, kind: DatabaseReader.Kind) -> String {
        guard kind == .coreData, let seconds = Double(value), seconds > 1e8, seconds < 3e9 else { return value }
        let upper = column.uppercased()
        guard upper.contains("DATE") || upper.hasSuffix("AT") || upper.contains("TIME") else { return value }
        let date = Date(timeIntervalSinceReferenceDate: seconds)
        return "\(date.formatted(date: .numeric, time: .standard)) (\(value))"
    }
}
