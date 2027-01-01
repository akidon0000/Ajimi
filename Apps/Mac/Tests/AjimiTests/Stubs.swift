import AjimiKit
import Foundation
import Testing

/// 通信の代わり。送り先の名前ごとに返事を決める。テストは並んで動くので、名前はテストごとに変える
final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Reply = @Sendable (URLRequest) async -> (status: Int, body: Data)
    private nonisolated(unsafe) static var replies: [String: Reply] = [:]
    private static let lock = NSLock()

    static func on(_ host: String, _ reply: @escaping Reply) { lock.withLock { replies[host] = reply } }
    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (request, reply) = (request, Self.lock.withLock { Self.replies[request.url?.host() ?? ""] })
        nonisolated(unsafe) let this = self
        Task { @Sendable in
            let (status, body) = await reply?(request) ?? (404, Data())
            this.client?.urlProtocol(this, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            this.client?.urlProtocol(this, didLoad: body)
            this.client?.urlProtocolDidFinishLoading(this)
        }
    }
}

/// simctl の代わり。解凍（ditto）だけは本物を使う
final class FakeSimctl: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    private let devices: [String]
    private let failing: Set<String>

    init(devices: [String], failing: Set<String> = []) {
        self.devices = devices
        self.failing = failing
    }

    /// その操作をした端末。呼んだ順
    func targets(of action: String) -> [String] { lock.withLock { _calls }.filter { $0.first == action }.map { action == "launch" ? $0[2] : $0[1] } }

    func run(_ executable: String, _ arguments: [String]) async throws -> Data {
        guard arguments.first == "simctl" else { return try await Command().run(executable, arguments) }
        let call = Array(arguments.dropFirst())
        lock.withLock { _calls.append(call) }
        if call[0] == "list" {
            let list = devices.map { #"{"udid":"\#($0)","name":"端末\#($0)","state":"Booted"}"# }.joined(separator: ",")
            return Data(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-1":[\#(list)]}}"#.utf8)
        }
        if call[0] == "install", failing.contains(call[1]) { throw AjimiError("空きが足りない") }
        return Data()
    }
}

/// 受け取るアプリの zip
func appArchive() async throws -> Data {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ajimi-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = folder.appending(path: "Sample.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let info: [String: Any] = ["CFBundleIdentifier": "com.example.sample", "MinimumOSVersion": "18.0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"]]
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: app.appending(path: "Info.plist"))
    let zip = folder.appending(path: "app.zip")
    _ = try await Command().run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
    return try Data(contentsOf: zip)
}

/// 条件がそろうまで待つ
@MainActor
func until(_ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
    for _ in 0 ..< 1500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition(), comment, sourceLocation: sourceLocation)
}
