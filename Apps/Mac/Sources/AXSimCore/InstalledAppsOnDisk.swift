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
        let fileManager = FileManager.default
        let applications = devicesRoot
            .appendingPathComponent(udid)
            .appendingPathComponent("data/Containers/Bundle/Application")
        let containers = (try? fileManager.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? []
        var apps = [InstalledApp]()
        for container in containers {
            let bundles = (try? fileManager.contentsOfDirectory(at: container, includingPropertiesForKeys: nil)) ?? []
            for bundle in bundles where bundle.pathExtension == "app" {
                guard let info = readInfo(of: bundle),
                      let bundleID = info["CFBundleIdentifier"] as? String else { continue }
                let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID
                apps.append(InstalledApp(bundleID: bundleID, displayName: name, isUserApp: true, dataContainer: nil, bundlePath: bundle.path))
            }
        }
        return apps.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private static func readInfo(of bundle: URL) -> [String: Any]? {
        let url = bundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
