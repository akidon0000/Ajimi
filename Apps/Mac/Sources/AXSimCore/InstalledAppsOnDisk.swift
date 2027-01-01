import Foundation

/// 端末に入っているユーザーのアプリを読む。
/// 起動中の端末は `simctl listapps` で読む。停止中の端末では listapps が失敗することがあるので（2026-11-23 に確かめた）、
/// 端末のフォルダの中の .app（Info.plist）から読む。
public extension Simctl {
    func userApps(udid: String, booted: Bool) async -> [InstalledApp] {
        if booted, let apps = try? await installedApps(udid: udid) {
            return apps.filter(\.isUserApp)
        }
        return InstalledAppsOnDisk.userApps(udid: udid)
    }
}

public enum InstalledAppsOnDisk {
    /// 既定の端末のフォルダ（`~/Library/Developer/CoreSimulator/Devices`）。
    public static var defaultDevicesRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
    }

    /// `data/Containers/Bundle/Application/<UUID>/<名前>.app/Info.plist` を読み、アプリの一覧にする。
    public static func userApps(udid: String, devicesRoot: URL = defaultDevicesRoot) -> [InstalledApp] {
        bundles(udid: udid, devicesRoot: devicesRoot).compactMap { bundle, info in
            guard let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
            let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID
            return InstalledApp(bundleID: bundleID, displayName: name, isUserApp: true, dataContainer: nil, bundlePath: bundle.path)
        }
        .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// 入っているアプリのフォルダと、その Info.plist。
    static func bundles(udid: String, devicesRoot: URL) -> [(url: URL, info: [String: Any])] {
        let fileManager = FileManager.default
        let applications = devicesRoot
            .appendingPathComponent(udid)
            .appendingPathComponent("data/Containers/Bundle/Application")
        let containers = (try? fileManager.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? []
        return containers
            .flatMap { (try? fileManager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "app" }
            .compactMap { bundle in readInfo(of: bundle).map { (bundle, $0) } }
    }

    private static func readInfo(of bundle: URL) -> [String: Any]? {
        let url = bundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
