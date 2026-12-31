import Foundation
import Testing
@testable import HidouzoKit

private let token = String(repeating: "a", count: 43)
private func link(server: String = "https://ios.example.com", token: String = token, pr: String = "24") -> URL {
    var url = URLComponents(string: "hidouzo://open")!
    url.queryItems = [.init(name: "server", value: server), .init(name: "token", value: token), .init(name: "pr", value: pr), .init(name: "title", value: "ヘッダー & 色")]
    return url.url!
}

@Suite struct OpenRequestTests {
    @Test func PRのページのリンクを読む() throws {
        let request = try OpenRequest(url: link(server: "https://iOS.example.com/anything?x=1"))
        #expect(request.server.absoluteString == "https://ios.example.com", "送り先は、サーバーの名前だけを使う")
        #expect(request.pullRequest == 24)
        #expect(request.title == "ヘッダー & 色")
        #expect(try OpenRequest(url: link(server: "http://127.0.0.1:8787")).server.port == 8787)
    }

    @Test(arguments: [
        link(server: "http://ios.example.com"), link(server: "file:///etc/passwd"), link(server: "https://user:pw@ios.example.com"), link(server: ""),
        link(token: "short"), link(token: token + "\r\nX: y"), link(pr: "0"), link(pr: "x"),
        URL(string: "hidouzo://other?pr=1")!, URL(string: "https://open?pr=1")!
    ])
    func 危ないリンクや壊れたリンクは断る(url: URL) {
        #expect(throws: HidouzoError.self) { try OpenRequest(url: url) }
    }
}

@Suite struct SimulatorTests {
    private let devices = [
        Device(id: "ipad", name: "iPad Pro", osVersion: "27.3", isBooted: false),
        Device(id: "new", name: "iPhone 17 Pro", osVersion: "27.3", isBooted: false),
        Device(id: "old", name: "iPhone 16", osVersion: "26.10", isBooted: true)
    ]

    @Test func 前に選んだもの_起動中_新しいiPhoneの順に選ぶ() throws {
        #expect(try Simulator.choose(from: devices, preferred: "ipad", minimumOS: "18.0").id == "ipad")
        #expect(try Simulator.choose(from: devices, preferred: "gone", minimumOS: "26.9").id == "old")
        #expect(try Simulator.choose(from: devices, preferred: "old", minimumOS: "27").id == "new", "古い OS の端末は選ばない")
        #expect(throws: HidouzoError.self) { try Simulator.choose(from: devices, preferred: nil, minimumOS: "28.0") }
    }

    @Test func 端末の一覧を新しい順に読み_貸し出し用は出さない() async throws {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[{"udid":"A","name":"iPhone 16","state":"Booted"}],
        "com.apple.CoreSimulator.SimRuntime.watchOS-27-0":[{"udid":"W","name":"Watch","state":"Shutdown"}],
        "com.apple.CoreSimulator.SimRuntime.iOS-27-3":[{"udid":"S","name":"WebIOSSim iPhone 17 Pro #1","state":"Booted"},{"udid":"B","name":"iPhone 17","state":"Shutdown"}]}}
        """
        let found = try await Simulator(command: FakeCommand { _ in Data(json.utf8) }).devices()
        #expect(found == [Device(id: "B", name: "iPhone 17", osVersion: "27.3", isBooted: false), Device(id: "A", name: "iPhone 16", osVersion: "26.4", isBooted: true)])
    }
}

@Suite struct ShowTests {
    @Test(arguments: [
        (true, ["/usr/bin/open", "-a", "/X/Developer/Applications/Simulator.app", "--args", "-CurrentDeviceUDID", "A"]),
        (false, ["/usr/bin/open", "devices://device/open?id=A"])
    ])
    func SimulatorアプリがなければDeviceHubで開く(hasSimulatorApp: Bool, expected: [String]) async throws {
        let calls = Calls()
        let command = FakeCommand { calls.add($0); return Data("/X/Developer\n".utf8) }
        try await Simulator(command: command, fileExists: { _ in hasSimulatorApp }).show(Device(id: "A", name: "iPhone", osVersion: "27.3", isBooted: true))
        #expect(calls.all.last == expected)
    }
}

@Suite struct AppBundleTests {
    private func folder(_ info: [String: Any]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hidouzo-test-\(UUID().uuidString)")
        let app = folder.appending(path: "My App.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: app.appending(path: "Info.plist"))
        return folder
    }

    @Test func Simulator向けのアプリだけを読む() throws {
        let good = try folder(["CFBundleIdentifier": "com.example.app", "MinimumOSVersion": "18.0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"]])
        let app = try AppBundle(in: good)
        #expect(app.identifier == "com.example.app")
        #expect(app.minimumOS == "18.0")
        let mac = try folder(["CFBundleIdentifier": "com.example.app", "CFBundleSupportedPlatforms": ["MacOSX"]])
        #expect(throws: HidouzoError.self) { try AppBundle(in: mac) }
        let option = try folder(["CFBundleIdentifier": "--stdout=/tmp/x", "CFBundleSupportedPlatforms": ["iPhoneSimulator"]])
        #expect(throws: HidouzoError.self) { try AppBundle(in: option) }
        for folder in [good, mac, option] { try FileManager.default.removeItem(at: folder) }
    }
}

@Suite struct CommandTests {
    @Test func 大きな出力でも止まらず_失敗は理由を返す() async throws {
        let data = try await Command().run("/usr/bin/head", ["-c", "1000000", "/dev/zero"])
        #expect(data.count == 1_000_000)
        await #expect(throws: HidouzoError("だめ")) { try await Command().run("/bin/sh", ["-c", "echo だめ >&2; exit 3"]) }
    }
}

struct FakeCommand: CommandRunning {
    let reply: @Sendable ([String]) -> Data
    func run(_ executable: String, _ arguments: [String]) async throws -> Data { reply([executable] + arguments) }
}

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [[String]] = []
    var all: [[String]] { lock.withLock { values } }
    func add(_ call: [String]) { lock.withLock { values.append(call) } }
}
