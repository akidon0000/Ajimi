@testable import AXSimCore
import Foundation
import SQLite3
import Testing

struct InspectionTests {
    @Test("launchctl list からアプリのプロセスを読む")
    func parsesRunningApplications() {
        let text = """
        PID\tStatus\tLabel
        19640\t0\tUIKitApplication:com.apple.Preferences[9d7d][rb-legacy]
        17920\t0\tcom.apple.mediaremoted
        -\t0\tUIKitApplication:com.example.Stopped[1111]
        """
        #expect(Simctl.parseRunningApplications(text) == [19640: "com.apple.Preferences"])
    }

    @Test("要素の ID からプロセス ID を取り出す")
    func applicationPID() {
        #expect(AXSnapshot(root: AXNode(id: "31111-5988427337169013146")).applicationPID == 31111)
    }

    @Test("Swift の総称型のクラス名を読める形にする")
    func demanglesSwiftClassNames() {
        #expect(SwiftNames.demangle("_TtC7dtuhidd16IndigoHIDSession") == "dtuhidd.IndigoHIDSession")
        #expect(SwiftNames.demangle("UINavigationController") == "UINavigationController")
    }

    @Test("エージェントの書き出しから画面と Realm を読む")
    func parsesAgentDump() {
        let dump = AgentDump.parse(payload: [
            "viewControllers": [["class": "UINavigationController", "title": ""], ["class": "SettingsViewController", "title": "設定"]],
            "realm": [
                "path": "/tmp/default.realm",
                "classes": ["Dog": ["count": 1, "rows": [["type": "dictionary", "value": ["name": ["type": "string", "value": "ポチ"]]]]]]
            ]
        ])
        #expect(dump.viewControllers.last == AgentDump.ViewControllerInfo(className: "SettingsViewController", title: "設定"))
        #expect(dump.realm?.classes.first?.name == "Dog")
        #expect(dump.realm?.classes.first?.rows.first == .dictionary(["name": .string("ポチ")]))
    }

    @Test("Core Data のテーブルを実体の名前で読み、履歴のテーブルは出さない")
    func readsCoreDataStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("axsim-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Library/Application Support"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("Library/Application Support/default.store").path
        var database: OpaquePointer?
        #expect(sqlite3_open(path, &database) == SQLITE_OK)
        let statements = [
            "CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME VARCHAR)",
            "INSERT INTO Z_PRIMARYKEY VALUES (1, 'Memo')",
            "CREATE TABLE ZMEMO (Z_PK INTEGER, ZTITLE VARCHAR)",
            "INSERT INTO ZMEMO VALUES (1, '牛乳を買う')",
            "CREATE TABLE ACHANGE (Z_PK INTEGER)"
        ]
        for sql in statements {
            #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
        }
        sqlite3_close(database)

        let files = DatabaseReader.files(in: directory.path)
        #expect(files.map(\.kind) == [.coreData])
        let tables = try DatabaseReader.tables(of: #require(files.first))
        #expect(tables.map(\.name) == ["Memo"])
        #expect(tables.first?.rows == [["1", "牛乳を買う"]])
    }
}

struct AccessibilitySettingTests {
    @Test("ヘルパーの出力から設定の値を読む")
    func parseSettingsOutput() {
        let output = "_AXSEnhanceTextLegibilityEnabled=1\n_AXSGrayscaleEnabled=0\n_AXSUnknown=1\nbroken\n"
        let states = AccessibilitySetting.parse(output)
        #expect(states == [.boldText: true, .grayscale: false])
    }

    @Test("反転はスマートとクラシックのどちらか一方")
    func invertIsExclusive() {
        #expect(AccessibilitySetting.smartInvert.exclusive == .classicInvert)
        #expect(AccessibilitySetting.classicInvert.exclusive == .smartInvert)
        #expect(AccessibilitySetting.boldText.exclusive == nil)
    }

    @Test("関数の名前はすべて別")
    func symbolNamesAreUnique() {
        let getters = AccessibilitySetting.allCases.map(\.getter)
        let setters = AccessibilitySetting.allCases.map(\.setter)
        #expect(Set(getters).count == getters.count)
        #expect(Set(setters).count == setters.count)
    }
}
