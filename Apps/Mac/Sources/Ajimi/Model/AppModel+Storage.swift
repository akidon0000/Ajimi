import AXSimCore
import Foundation

/// 読んだ値の記録。前に読んだ値と違うときに、変わった時刻を入れる。
struct ValueRecord {
    var value: PlistValue
    /// 変わったのを見つけた時刻。最初に読んだだけのときは nil（いつ変わったかは分からない）。
    var changedAt: Date?
}

/// アプリの大きさ。バンドルとデータのフォルダを、別々に測る。
struct AppSize: Equatable {
    var bundle: Int64?
    var data: Int64?
}

/// アプリの一覧と、UserDefaults / Keychain の閲覧。
struct StorageState {
    var apps = [InstalledApp]()
    var selectedBundleID: String?
    var defaults = [DefaultsDomain]()
    /// 読んだ値の記録（「端末|ドメイン|キー」→ 記録）。直近に変わった順に並べるのに使う。
    var valueHistory = [String: ValueRecord]()
    var appSize: AppSize?
    var proxy: SystemProxy?
    var keychain = [KeychainItem]()
    /// データコンテナの中のデータベース（SwiftData、Core Data、SQLite、Realm）。
    var databases = [DatabaseReader.File]()
    /// 開いたデータベースのテーブル（パス → テーブル）。
    var tables = [String: [DatabaseReader.Table]]()
    var realm: AgentDump.RealmContents?
    var isLoading = false
    var defaultsError: String?
    var keychainError: String?
    var loadedAt: Date?

    var selectedApp: InstalledApp? {
        apps.first { $0.bundleID == selectedBundleID }
    }

    var userApps: [InstalledApp] {
        apps.filter(\.isUserApp)
    }

    var systemApps: [InstalledApp] {
        apps.filter { !$0.isUserApp }
    }
}

extension AppModel {
    func loadApps() async {
        guard let device = selectedDevice, device.isBooted else { return }
        do {
            storage.apps = try await simctl.installedApps(udid: device.udid)
            if storage.selectedBundleID == nil {
                // 画面に出ているアプリを最初に選ぶ。ホーム画面などで分からなければ、入っている最初のアプリ
                var front = screenInfo?.bundleID
                if front == nil, let pid = snapshot?.applicationPID {
                    front = try? await simctl.runningApplications(udid: device.udid)[pid]
                }
                let frontApp = storage.userApps.first { $0.bundleID == front }
                storage.selectedBundleID = (frontApp ?? storage.userApps.first)?.bundleID
            }
        } catch {
            storage.defaultsError = error.localizedDescription
        }
    }

    func launch(_ app: InstalledApp, withAgent: Bool) async {
        guard let device = selectedDevice else { return }
        do {
            if withAgent {
                try await KeychainReader.launchWithAgent(udid: device.udid, bundleID: app.bundleID, simctl: simctl)
                agentBundleIDs.insert(app.bundleID)
            } else {
                try await simctl.launch(udid: device.udid, bundleID: app.bundleID)
            }
            storage.selectedBundleID = app.bundleID
            if withAgent {
                // エージェントが最初の書き出しを終えるのを待ってから読む
                try? await Task.sleep(for: .seconds(1))
                await loadStorage()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadStorage() async {
        guard let device = selectedDevice, let app = storage.selectedApp else { return }
        storage.isLoading = true
        defer { storage.isLoading = false }
        storage.defaults = await UserDefaultsReader.read(udid: device.udid, app: app, simctl: simctl)
        recordValues(udid: device.udid, domains: storage.defaults)
        storage.defaultsError = nil
        do {
            storage.keychain = try await KeychainReader.read(udid: device.udid, app: app, simctl: simctl)
            storage.keychainError = nil
        } catch {
            storage.keychain = []
            storage.keychainError = error.localizedDescription
        }
        if let container = app.dataContainer {
            storage.databases = await Task.detached { DatabaseReader.files(in: container) }.value
            storage.tables = [:]
        }
        if storage.databases.contains(where: { $0.kind == .realm }) {
            storage.realm = try? await AgentDump.request(udid: device.udid, app: app, simctl: simctl, timeout: .seconds(2)).realm
        } else {
            storage.realm = nil
        }
        await loadOverview(app: app)
        storage.loadedAt = Date()
    }

    /// UserDefaults だけを読み直す。画面を開いているあいだ、変わった値をすぐ見つけるために定期的に呼ぶ。
    func refreshDefaults() async {
        guard let device = selectedDevice, let app = storage.selectedApp, !storage.isLoading else { return }
        let domains = await UserDefaultsReader.read(udid: device.udid, app: app, simctl: simctl)
        recordValues(udid: device.udid, domains: domains)
        storage.defaults = domains
    }

    /// 読んだ値を記録する。前に読んだ値と違えば、変わった時刻を今にする。
    func recordValues(udid: String, domains: [DefaultsDomain]) {
        let now = Date()
        for domain in domains {
            for (key, value) in domain.values {
                let id = "\(udid)|\(domain.name)|\(key)"
                if let previous = storage.valueHistory[id] {
                    if previous.value != value {
                        storage.valueHistory[id] = ValueRecord(value: value, changedAt: now)
                    }
                } else {
                    storage.valueHistory[id] = ValueRecord(value: value, changedAt: nil)
                }
            }
        }
    }

    /// アプリの大きさと、Mac の通信のプロキシを読む。大きさは大きいフォルダだと時間がかかるので、裏で測る。
    func loadOverview(app: InstalledApp) async {
        storage.proxy = await SystemProxy.read()
        let bundle = app.bundlePath
        let data = app.dataContainer
        storage.appSize = nil
        let size = await Task.detached {
            AppSize(bundle: bundle.map { DirectorySize.bytes(at: $0) }, data: data.map { DirectorySize.bytes(at: $0) })
        }.value
        if storage.selectedBundleID == app.bundleID {
            storage.appSize = size
        }
    }

    func loadTables(of file: DatabaseReader.File) async {
        guard storage.tables[file.path] == nil else { return }
        do {
            storage.tables[file.path] = try await Task.detached { try DatabaseReader.tables(of: file) }.value
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 表示の設定

    func setContentSize(_ size: ContentSizeCategory) async {
        guard let device = selectedDevice else { return }
        await run { try await self.simctl.setContentSize(udid: device.udid, size) }
        contentSize = size
    }

    func setAppearance(dark: Bool) async {
        guard let device = selectedDevice else { return }
        await run { try await self.simctl.setAppearance(udid: device.udid, dark: dark) }
    }

    func setIncreaseContrast(_ enabled: Bool) async {
        guard let device = selectedDevice else { return }
        await run { try await self.simctl.setIncreaseContrast(udid: device.udid, enabled: enabled) }
    }

    private func run(_ operation: () async throws -> Void) async {
        do {
            try await operation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
