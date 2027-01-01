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
            "使える Xcode が見つかりません。/Applications に Xcode を入れて、一度起動してください。"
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

/// Xcode の Developer ディレクトリ。DEVELOPER_DIR、xcode-select の先、/Applications の一番新しい Xcode の順に、使えるものを選ぶ。
public enum DeveloperDirectory {
    public static func resolve() throws -> String {
        let environment = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
        guard let path = choose(preferred: [environment, selected()].compactMap { $0 }, applications: "/Applications") else {
            throw SimulatorError.developerDirectoryNotFound
        }
        return path
    }

    /// このプロセスと、ここから起動する `xcrun` が、選んだ Xcode を使うようにする。見つからなければ何もしない。
    public static func activate() {
        if let path = try? resolve() {
            setenv("DEVELOPER_DIR", path, 1)
        }
    }

    static func choose(preferred: [String], applications: String) -> String? {
        if let path = preferred.first(where: isUsable) {
            return path
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: applications)) ?? []
        return names.filter { $0.hasSuffix(".app") }
            .map { "\(applications)/\($0)/Contents" }
            .filter { isUsable("\($0)/Developer") }
            .max { version($0).compare(version($1), options: .numeric) == .orderedAscending }
            .map { "\($0)/Developer" }
    }

    /// 消しかけや展開の途中の Xcode は、フォルダがあっても simctl が無い。
    private static func isUsable(_ developer: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: "\(developer)/usr/bin/simctl")
    }

    private static func version(_ contents: String) -> String {
        NSDictionary(contentsOfFile: "\(contents)/Info.plist")?["CFBundleShortVersionString"] as? String ?? "0"
    }

    private static func selected() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        // DEVELOPER_DIR があると、その値がそのまま返る
        process.environment = [:]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.isEmpty ? nil : path
    }
}
