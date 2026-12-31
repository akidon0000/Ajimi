import Foundation
import Testing
@testable import HidouzoKit

@Suite struct ScreenGeometryTests {
    @Test func 押した場所を画面の割合に直し_外に出たら端に寄せる() {
        let size = CGSize(width: 200, height: 400)
        #expect(ScreenGeometry.ratio(of: CGPoint(x: 50, y: 300), in: size) == CGPoint(x: 0.25, y: 0.75))
        #expect(ScreenGeometry.ratio(of: CGPoint(x: -20, y: 900), in: size) == CGPoint(x: 0, y: 1))
        #expect(ScreenGeometry.ratio(of: CGPoint(x: 1, y: 1), in: .zero) == nil)
    }

    @Test func 縦横の比を保って収める() {
        #expect(ScreenGeometry.fit(CGSize(width: 100, height: 200), in: CGSize(width: 500, height: 400)) == CGSize(width: 200, height: 400))
        #expect(ScreenGeometry.fit(CGSize(width: 100, height: 200), in: CGSize(width: 100, height: 400)) == CGSize(width: 100, height: 200))
        #expect(ScreenGeometry.fit(.zero, in: CGSize(width: 1, height: 1)) == .zero)
    }
}

@Suite struct ScrollFingerTests {
    private let size = CGSize(width: 200, height: 400)

    @Test func スクロールを_押す_動かす_離すに直す() {
        var finger = ScrollFinger()
        #expect(finger.began(at: CGPoint(x: 0.5, y: 0.5)) == [.down(CGPoint(x: 0.5, y: 0.5))])
        #expect(finger.moved(by: CGSize(width: 0, height: -40), in: size, at: .zero) == [.move(CGPoint(x: 0.5, y: 0.4))])
        #expect(finger.ended() == [.up(CGPoint(x: 0.5, y: 0.4))])
        #expect(finger.ended() == [], "指を置いていなければ離さない")
    }

    @Test func 始まりを取りこぼしたら今の位置に指を置き_二重には置かない() {
        var finger = ScrollFinger()
        let point = CGPoint(x: 0.5, y: 0.5)
        #expect(finger.moved(by: CGSize(width: 0, height: 9), in: size, at: point) == [.down(point)])
        #expect(finger.began(at: point) == [.up(point), .down(point)])
    }
}

@Suite struct KeyStateTests {
    @Test func 押したキーだけを離し_繰り返しは送らない() {
        var keys = KeyState()
        #expect(keys.down(4, withCommand: false) == .down(4))
        #expect(keys.down(4, withCommand: false) == nil, "押し続けたときの繰り返しは iOS がつける")
        #expect(keys.up(4) == .up(4))
        #expect(keys.up(4) == nil)
    }

    @Test func Commandと一緒のキーは押して離すまでを一度に送る() {
        var keys = KeyState()
        #expect(keys.modifier(0xE3) == .down(0xE3))
        #expect(keys.down(6, withCommand: true) == .tap(6), "Command を押している間は、離した知らせが来ない")
        #expect(keys.up(6) == nil)
        #expect(keys.modifier(0xE3) == .up(0xE3))
    }

    @Test func CapsLockは一度に送り_窓を離れたら全部離す() {
        var keys = KeyState()
        #expect(keys.modifier(KeyState.capsLock) == .tap(KeyState.capsLock))
        _ = keys.modifier(0xE1)
        _ = keys.down(4, withCommand: false)
        #expect(Set(keys.releaseAll()) == [.up(0xE1), .up(4)])
        #expect(keys.releaseAll() == [])
    }
}

@Suite(.serialized) struct LauncherTests {
    @Test func 起動してから画面を出し_そのあとでアプリを入れて開く() async throws {
        let calls = Calls()
        let command = FakeCommand { call in
            calls.add(call)
            if call[0] == "/usr/bin/ditto" { try? makeApp(in: URL(filePath: call.last!)) }
            if call.contains("list") {
                return Data(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-3":[{"udid":"A","name":"iPhone 17","state":"Shutdown"}]}}"#.utf8)
            }
            return Data()
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ZipResponse.self]
        var link = URLComponents(string: "hidouzo://open")!
        link.queryItems = [.init(name: "server", value: "https://ios.example.com"), .init(name: "token", value: String(repeating: "a", count: 43)), .init(name: "pr", value: "7")]
        let device = try await Launcher(command: command, downloader: Downloader(configuration: configuration))
            .open(OpenRequest(url: link.url!), preferredDevice: nil, present: { calls.add(["present", $0.id]) }, onStep: { _ in })
        #expect(device.id == "A")
        let order = calls.all.map { $0[0] == "present" ? "present" : $0.count > 2 ? $0[2] : "" }.filter { ["bootstatus", "present", "install", "launch"].contains($0) }
        #expect(order == ["bootstatus", "present", "install", "launch"])
    }
}

private func makeApp(in folder: URL) throws {
    let app = folder.appending(path: "My.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let info: [String: Any] = ["CFBundleIdentifier": "com.example.app", "MinimumOSVersion": "18.0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"]]
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: app.appending(path: "Info.plist"))
}

private final class ZipResponse: URLProtocol {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("zip".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
