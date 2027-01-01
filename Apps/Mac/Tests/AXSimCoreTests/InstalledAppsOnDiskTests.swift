@testable import AXSimCore
import Foundation
import Testing

struct InstalledAppsOnDiskTests {
    /// 端末のフォルダの形（Bundle/Application/<UUID>/<名前>.app/Info.plist）を一時的に作る。
    private func makeDevice(apps: [(bundleID: String, name: String)]) throws -> (root: URL, udid: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let udid = "TEST-UDID"
        for app in apps {
            let bundle = root
                .appendingPathComponent(udid)
                .appendingPathComponent("data/Containers/Bundle/Application/\(UUID().uuidString)")
                .appendingPathComponent("\(app.name).app")
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": app.bundleID, "CFBundleName": app.name]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: bundle.appendingPathComponent("Info.plist"))
        }
        return (root, udid)
    }

    @Test("端末のフォルダの .app から、バンドル ID と名前を読む")
    func readsBundleIDsFromDisk() throws {
        let (root, udid) = try makeDevice(apps: [("com.example.todo", "Todo"), ("com.example.notes", "Notes")])
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = InstalledAppsOnDisk.userApps(udid: udid, devicesRoot: root)
        #expect(apps.map(\.bundleID) == ["com.example.notes", "com.example.todo"])
        #expect(apps.map(\.displayName) == ["Notes", "Todo"])
        let userFlags = apps.map(\.isUserApp)
        #expect(userFlags == [true, true])
    }

    @Test("アプリが無い端末は空の一覧を返す")
    func emptyDeviceHasNoApps() throws {
        let (root, udid) = try makeDevice(apps: [])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(InstalledAppsOnDisk.userApps(udid: udid, devicesRoot: root).isEmpty)
    }

    @Test("存在しない端末は空の一覧を返す")
    func missingDeviceReturnsEmpty() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(InstalledAppsOnDisk.userApps(udid: "NOPE", devicesRoot: root).isEmpty)
    }
}
