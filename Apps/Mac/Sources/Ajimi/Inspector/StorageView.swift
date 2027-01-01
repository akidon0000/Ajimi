import AXSimCore
import SwiftUI

/// アプリの保存データ（UserDefaults と Keychain）、アプリの大きさ、Mac の通信のプロキシ。
struct StorageView: View {
    @Bindable var model: AppModel
    @State private var revealSecrets = false
    @State private var keychainQuery = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.storage.selectedApp == nil {
                ContentUnavailableView("Choose an App", systemImage: "square.grid.2x2", description: Text("Pick an app to read its UserDefaults and Keychain."))
            } else {
                List {
                    overviewSection
                    StorageDefaultsSection(model: model)
                    keychainSection
                    DatabaseSection(model: model)
                }
            }
        }
        .task(id: model.storage.selectedBundleID) {
            await model.loadStorage()
            // 画面を開いているあいだ、UserDefaults の変化を見つけられるように、少し間を置いて読み直す
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await model.refreshDefaults()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("App", selection: $model.storage.selectedBundleID) {
                Section("Your Apps") {
                    ForEach(model.storage.userApps) { app in
                        Text(app.displayName).tag(Optional(app.bundleID))
                    }
                }
                Section("System Apps") {
                    ForEach(model.storage.systemApps) { app in
                        Text(app.displayName).tag(Optional(app.bundleID))
                    }
                }
            }
            HStack {
                Button {
                    Task { await model.loadStorage() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .disabled(model.storage.isLoading)
                if let app = model.storage.selectedApp {
                    Button {
                        Task { await model.launch(app, withAgent: true) }
                    } label: {
                        Label("Launch with Injection", systemImage: "bolt.horizontal")
                    }
                    .help("Relaunches the app with a small inspector library so its Keychain and live UserDefaults can be read.")
                }
                Spacer()
                if model.storage.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .padding(12)
    }

    /// アプリの大きさと、Mac の通信のプロキシ。
    private var overviewSection: some View {
        Section("Overview") {
            LabeledContent("App") {
                sizeText(model.storage.appSize?.bundle)
            }
            LabeledContent("Data") {
                sizeText(model.storage.appSize?.data)
            }
            LabeledContent("Mac Proxy") {
                Text(proxyText)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            if let exceptions = model.storage.proxy?.exceptions, !exceptions.isEmpty {
                DisclosureGroup("\(exceptions.count) proxy exceptions") {
                    ForEach(exceptions, id: \.self) { exception in
                        Text(exception).font(.callout.monospaced())
                    }
                }
            }
        }
    }

    private func sizeText(_ bytes: Int64?) -> some View {
        Group {
            if let bytes {
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            } else {
                Text("Measuring…")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout.monospacedDigit())
    }

    private var proxyText: String {
        guard let proxy = model.storage.proxy else { return String(localized: "Reading…") }
        guard proxy.isUsed else { return String(localized: "Not Used") }
        var lines = [String]()
        if let http = proxy.http {
            lines.append("HTTP \(http.text)")
        }
        if let https = proxy.https {
            lines.append("HTTPS \(https.text)")
        }
        if let socks = proxy.socks {
            lines.append("SOCKS \(socks.text)")
        }
        if let pac = proxy.pacURL {
            lines.append("PAC \(pac)")
        }
        return lines.joined(separator: "\n")
    }

    private var keychainSection: some View {
        Section {
            if let error = model.storage.keychainError {
                Text(error).font(.callout).foregroundStyle(.secondary)
            } else if model.storage.keychain.isEmpty {
                Text("No Keychain items").foregroundStyle(.secondary)
            }
            ForEach(filteredKeychain) { item in
                DisclosureGroup {
                    if let data = item.data {
                        LabeledContent("Data") {
                            Text(revealSecrets ? data.summary : String(repeating: "•", count: 12))
                                .textSelection(.enabled)
                                .font(.callout.monospaced())
                        }
                    }
                    ForEach(item.attributes.keys.sorted(), id: \.self) { key in
                        if let value = item.attributes[key] {
                            PlistRow(key: KeychainAttributeName.describe(key), value: value)
                        }
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.title)
                        Text([item.itemClassName, item.account].compactMap(\.self).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text("Keychain")
                TextField("Search", text: $keychainQuery)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(maxWidth: 180)
                Spacer()
                Toggle("Show Secrets", isOn: $revealSecrets)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
    }

    private var filteredKeychain: [KeychainItem] {
        guard !keychainQuery.isEmpty else { return model.storage.keychain }
        return model.storage.keychain.filter { item in
            item.title.localizedCaseInsensitiveContains(keychainQuery)
                || (item.account ?? "").localizedCaseInsensitiveContains(keychainQuery)
        }
    }
}

/// plist の値の 1 行。入れ子は開いて見られる。
struct PlistRow: View {
    let key: String
    let value: PlistValue

    var body: some View {
        if let children = value.children {
            DisclosureGroup {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    PlistRow(key: child.key, value: child.value)
                }
            } label: {
                label
            }
        } else {
            label
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key)
                .font(.callout.monospaced())
            Spacer(minLength: 12)
            Text(value.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .lineLimit(4)
            Text(value.typeName)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

/// Keychain の属性の略号（svce など）を読める名前にする。
enum KeychainAttributeName {
    static let names: [String: String] = [
        "acct": "Account", "svce": "Service", "agrp": "Access Group", "labl": "Label",
        "cdat": "Created", "mdat": "Modified", "pdmn": "Accessible", "srvr": "Server",
        "ptcl": "Protocol", "port": "Port", "path": "Path", "desc": "Description",
        "icmt": "Comment", "gena": "Generic", "sync": "Synchronizable", "tomb": "Tombstone",
        "accc": "Access Control", "musr": "Multi-user", "sha1": "SHA-1", "class": "Class"
    ]

    static func describe(_ key: String) -> String {
        guard let name = names[key] else { return key }
        return "\(name) (\(key))"
    }
}
