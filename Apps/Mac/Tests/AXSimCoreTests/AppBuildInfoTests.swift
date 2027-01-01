import Foundation
import Testing
@testable import AXSimCore

@Suite("アプリの版とビルド")
struct AppBuildInfoTests {
    private func read(_ extra: [String: String], bundleID: String = "com.example.app") throws -> AppBuildInfo? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("devices-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("U/data/Containers/Bundle/Application/X/App.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.example.app", "CFBundleName": "App"].merging(extra) { $1 }
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        return AppBuildInfo.read(udid: "U", bundleID: bundleID, devicesRoot: root)
    }

    @Test("版とビルド番号を読む。無いものは出さない")
    func version() throws {
        #expect(try read(["CFBundleShortVersionString": "1.2", "CFBundleVersion": "34"])?.versionText == "1.2 (34)")
        #expect(try read(["CFBundleShortVersionString": "1.2"])?.versionText == "1.2")
        let app = try read([:])
        #expect(app != nil && app?.versionText == nil)
    }

    @Test("Xcode から動かすと空になる値を、ブランチとして出さない")
    func emptyBranch() throws {
        let app = try read(["GitBranch": "", "GitCommit": ""])
        #expect(app != nil && app?.branch == nil)
        #expect(try read(["GitBranch": "main"])?.branch == "main")
    }

    @Test("入っていないアプリ（ホーム画面など）は nil")
    func missing() throws {
        #expect(try read([:], bundleID: "com.apple.springboard") == nil)
    }
}
