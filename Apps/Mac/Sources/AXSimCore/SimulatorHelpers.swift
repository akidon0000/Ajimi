import CryptoKit
import Foundation

/// シミュレーターのアプリに入れるエージェントを、初回にビルドしてキャッシュする。
public enum SimulatorHelpers {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedAgent: URL?
    private nonisolated(unsafe) static var cachedSettingsTool: URL?
    private nonisolated(unsafe) static var cachedCameraAgent: URL?

    /// エージェント（dylib）の場所。無ければビルドする。
    public static func agent() async throws -> URL {
        if let cached = lock.withLock({ cachedAgent }) {
            return cached
        }
        let directory = cacheDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let agent = directory.appendingPathComponent("axsim-agent.dylib")
        if !FileManager.default.fileExists(atPath: agent.path) {
            try await compile(source: HelperSources.agent, output: agent, extraArguments: ["-dynamiclib", "-framework", "Security", "-framework", "UIKit"])
        }
        lock.withLock { cachedAgent = agent }
        return agent
    }

    /// カメラの映像を差し替える dylib の場所。シミュレーターの中の、これから起動するアプリすべてに差し込む。
    public static func cameraAgent() async throws -> URL {
        if let cached = lock.withLock({ cachedCameraAgent }) {
            return cached
        }
        let directory = cacheDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let agent = directory.appendingPathComponent("axsim-camera.dylib")
        if !FileManager.default.fileExists(atPath: agent.path) {
            try await compile(
                source: HelperSources.cameraAgent, output: agent,
                // AVFoundation などは、差し込まれた先のアプリが読んでいるものを使う（システムのデーモンに余計に読ませない）
                extraArguments: ["-dynamiclib", "-undefined", "dynamic_lookup", "-framework", "UIKit"]
            )
        }
        lock.withLock { cachedCameraAgent = agent }
        return agent
    }

    /// アクセシビリティの設定（VoiceOver も）を切り替えるコマンドの場所。無ければビルドする。
    public static func settingsTool() async throws -> URL {
        if let cached = lock.withLock({ cachedSettingsTool }) {
            return cached
        }
        let directory = cacheDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tool = directory.appendingPathComponent("axsim-settings")
        if !FileManager.default.fileExists(atPath: tool.path) {
            try await compile(source: HelperSources.settingsTool, output: tool, extraArguments: [])
        }
        lock.withLock { cachedSettingsTool = tool }
        return tool
    }

    /// ソースが変わったら別のディレクトリにビルドし直す。
    static func cacheDirectory() -> URL {
        let digest = SHA256.hash(data: Data((HelperSources.agent + HelperSources.settingsTool + HelperSources.cameraAgent).utf8))
        let version = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("dev.akidon0000.ajimi/agent/\(version)", isDirectory: true)
    }

    static func compile(source: String, output: URL, extraArguments: [String]) async throws {
        let sourceURL = output.deletingPathExtension().appendingPathExtension("m")
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        #if arch(arm64)
        let target = "arm64-apple-ios15.0-simulator"
        #else
        let target = "x86_64-apple-ios15.0-simulator"
        #endif
        let arguments = [
            "--sdk", "iphonesimulator", "clang",
            "-fobjc-arc", "-O2", "-target", target,
            "-framework", "Foundation"
        ] + extraArguments + [sourceURL.path, "-o", output.path]
        _ = try await Simctl.execute(executable: "/usr/bin/xcrun", arguments: arguments)
    }
}
