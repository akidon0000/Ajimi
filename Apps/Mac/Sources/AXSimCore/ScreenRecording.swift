import Foundation

/// スクリーンショット、画面の録画、動いているアプリの一覧。`simctl io` と `launchctl` を使う。
public extension Simctl {
    /// `display` は、画面が複数ある端末で撮る画面の番号。指定しないと、simctl が選べずに失敗する。
    func screenshot(udid: String, display: Int? = nil, to url: URL) async throws {
        try await run(["io", udid, "screenshot", "--type=png"] + (display.map { ["--display=\($0)"] } ?? []) + [url.path])
    }

    /// 画面の録画を始める。止めるときは `ScreenRecording.stop()`。
    func startRecording(udid: String, display: Int? = nil, to url: URL) throws -> ScreenRecording {
        try ScreenRecording(udid: udid, display: display, url: url)
    }

    /// シミュレーターの中で動いているアプリ（プロセス ID → バンドル ID）。
    func runningApplications(udid: String) async throws -> [Int32: String] {
        let data = try await spawn(udid: udid, executable: "launchctl", arguments: ["list"])
        return Self.parseRunningApplications(String(data: data, encoding: .utf8) ?? "")
    }

    /// `launchctl list` の「PID  Status  UIKitApplication:com.example.App[1a2b][rb-legacy]」を読む。
    static func parseRunningApplications(_ text: String) -> [Int32: String] {
        var result = [Int32: String]()
        for line in text.split(separator: "\n") {
            let columns = line.split(separator: "\t")
            guard columns.count >= 3, let pid = Int32(columns[0]) else { continue }
            let label = String(columns[2])
            guard label.hasPrefix("UIKitApplication:") else { continue }
            let bundleID = label.dropFirst("UIKitApplication:".count).prefix { $0 != "[" }
            result[pid] = String(bundleID)
        }
        return result
    }
}

/// 録画中の `simctl io recordVideo`。止めると動画のファイルが書き終わる。
public final class ScreenRecording: @unchecked Sendable {
    public let url: URL
    private let process: Process

    init(udid: String, display: Int?, url: URL) throws {
        self.url = url
        process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "io", udid, "recordVideo", "--codec=h264", "--force"] + (display.map { ["--display=\($0)"] } ?? []) + [url.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
    }

    public var isRunning: Bool {
        process.isRunning
    }

    /// Ctrl-C と同じ合図で止め、書き終わるのを待つ。
    public func stop() async {
        guard process.isRunning else { return }
        process.interrupt()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                self.process.waitUntilExit()
                continuation.resume()
            }
        }
    }
}

public extension AXSnapshot {
    /// ツリーの根（アプリ）のプロセス ID。要素の ID は「pid-オブジェクト ID」の形。
    var applicationPID: Int32? {
        root.id.split(separator: "-").first.flatMap { Int32($0) }
    }
}
