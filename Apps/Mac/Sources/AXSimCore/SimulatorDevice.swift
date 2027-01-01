import Foundation

/// シミュレーター 1 台の情報。
public struct SimulatorDevice: Sendable, Hashable, Codable, Identifiable {
    public var udid: String
    public var name: String
    public var state: String
    public var runtimeName: String
    public var runtimeIdentifier: String
    public var deviceTypeName: String
    public var dataPath: String
    public var isBooted: Bool
    public var isAvailable: Bool
    public var lastBootedAt: Date?

    public var id: String {
        udid
    }

    /// iOS / iPadOS の端末か（watchOS や tvOS は対象外）。
    public var isIOS: Bool {
        runtimeIdentifier.contains("iOS") || runtimeName.hasPrefix("iOS")
    }
}

public enum SimulatorError: LocalizedError, Sendable {
    case developerDirectoryNotFound
    case bridge(String)
    case deviceNotFound(String)
    case commandFailed(command: String, output: String)
    /// 最前面のアプリのツリーを取れない。起動の途中か、シミュレーターの中のブリッジが応えなくなっている。
    case noFrontmostApplication

    public var errorDescription: String? {
        switch self {
        case .developerDirectoryNotFound:
            "Xcode が見つかりません。xcode-select -s で Xcode を選んでください。"
        case let .bridge(message):
            message
        case let .deviceNotFound(udid):
            "シミュレーター \(udid) が見つかりません。"
        case let .commandFailed(command, output):
            "\(command) に失敗しました: \(output)"
        case .noFrontmostApplication:
            "最前面のアプリのアクセシビリティ情報を取れません。"
        }
    }
}

/// Xcode の Developer ディレクトリ。DEVELOPER_DIR があればそれ、無ければ xcode-select の値。
public enum DeveloperDirectory {
    public static func resolve() throws -> String {
        if let path = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !path.isEmpty {
            return path
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !path.isEmpty else { throw SimulatorError.developerDirectoryNotFound }
        return path
    }
}
