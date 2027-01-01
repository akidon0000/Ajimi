import Foundation

/// `xcrun simctl` の呼び出し。起動・アプリの一覧・表示設定など、公開のコマンドで足りる操作はこちらで行う。
public struct Simctl: Sendable {
    public init() {}

    @discardableResult
    public func run(_ arguments: [String], environment: [String: String] = [:]) async throws -> Data {
        try await Self.execute(executable: "/usr/bin/xcrun", arguments: ["simctl"] + arguments, environment: environment)
    }

    /// 子プロセスを動かし、標準出力を返す。`input` があれば標準入力に渡す。
    /// 終了コードが 0 でなければ、標準エラーの中身を添えて `commandFailed` を投げる。
    static func execute(
        executable: String,
        arguments: [String],
        environment: [String: String] = [:],
        input: Data? = nil
    ) async throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let stdin = input.map { _ in Pipe() }
        if let stdin {
            process.standardInput = stdin
        }
        let collector = OutputCollector(process: process)
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                collector.drain()
                if process.terminationStatus == 0 {
                    continuation.resume(returning: collector.output)
                } else {
                    continuation.resume(throwing: SimulatorError.commandFailed(
                        command: ([executable] + arguments).joined(separator: " "),
                        output: String(bytes: collector.error, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    ))
                }
            }
            do {
                try process.run()
            } catch {
                // 起動できなければ終わりの知らせは来ないので、ここで返す
                continuation.resume(throwing: error)
                return
            }
            // 書き込みに失敗しても、結果は終わりの知らせで返す（ここで返すと二重に返してしまう）
            if let stdin, let input {
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
        }
    }

    // MARK: - 端末

    public func boot(udid: String) async throws {
        do {
            try await run(["boot", udid])
        } catch let SimulatorError.commandFailed(_, output) where output.contains("current state: Booted") {
            return
        }
        try await run(["bootstatus", udid])
    }

    public func shutdown(udid: String) async throws {
        try await run(["shutdown", udid])
    }

    /// 端末の名前を変える（Xcode の端末の一覧に出る名前）。
    public func rename(udid: String, name: String) async throws {
        try await run(["rename", udid, name])
    }

    /// 中のアプリとデータごと複製する。終了している端末だけ複製できる。
    public func clone(udid: String, name: String) async throws {
        try await run(["clone", udid, name])
    }

    public func delete(udid: String) async throws {
        try await run(["delete", udid])
    }

    // MARK: - アプリ

    public func installedApps(udid: String) async throws -> [InstalledApp] {
        let data = try await run(["listapps", udid])
        // listapps は旧形式の plist を出すので plutil で JSON にする
        let json = try await Self.execute(
            executable: "/usr/bin/plutil",
            arguments: ["-convert", "json", "-r", "-o", "-", "--", "-"],
            input: data
        )
        guard let dictionary = try JSONSerialization.jsonObject(with: json) as? [String: [String: Any]] else { return [] }
        return dictionary.map { bundleID, info in InstalledApp(bundleID: bundleID, info: info) }
            .sorted { lhs, rhs in
                if lhs.isUserApp != rhs.isUserApp {
                    return lhs.isUserApp
                }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
    }

    public func launch(udid: String, bundleID: String, environment: [String: String] = [:], terminateRunning: Bool = true) async throws {
        var arguments = ["launch"]
        if terminateRunning {
            arguments.append("--terminate-running-process")
        }
        arguments += [udid, bundleID]
        // simctl は SIMCTL_CHILD_ を付けた環境変数を起動するアプリへ渡す
        let childEnvironment = Dictionary(uniqueKeysWithValues: environment.map { ("SIMCTL_CHILD_\($0.key)", $0.value) })
        try await run(arguments, environment: childEnvironment)
    }

    public func terminate(udid: String, bundleID: String) async throws {
        try await run(["terminate", udid, bundleID])
    }

    /// シミュレーターの中でコマンドを動かし、標準出力を返す。
    public func spawn(udid: String, executable: String, arguments: [String] = []) async throws -> Data {
        try await run(["spawn", udid, executable] + arguments)
    }

    /// シミュレーターの中で Darwin 通知を投げる。
    public func postNotification(udid: String, name: String) async throws {
        _ = try await spawn(udid: udid, executable: "notifyutil", arguments: ["-p", name])
    }

    /// シミュレーターの中で、アクセシビリティの要求を受けるブリッジ（CoreSimulatorBridge）を起動し直す。
    public func restartAccessibilityBridge(udid: String) async throws {
        _ = try await spawn(udid: udid, executable: "launchctl", arguments: ["kickstart", "-k", "user/foreground/com.apple.CoreSimulator.bridge"])
    }

    /// 起動しきるまで待つ。起動済みならすぐ返る。
    public func waitUntilBooted(udid: String) async throws {
        try await run(["bootstatus", udid])
    }

    // MARK: - VoiceOver

    /// シミュレーターの中の本物の VoiceOver が動いているか。
    public func isVoiceOverEnabled(udid: String) async throws -> Bool {
        let tool = try await SimulatorHelpers.settingsTool()
        let output = try await spawn(udid: udid, executable: tool.path, arguments: ["get", AccessibilitySetting.voiceOver.getter])
        return AccessibilitySetting.parse(String(data: output, encoding: .utf8) ?? "")[.voiceOver] ?? false
    }

    /// シミュレーターの中の本物の VoiceOver を入れる・切る。
    public func setVoiceOverEnabled(udid: String, _ enabled: Bool) async throws {
        try await setAccessibility(.voiceOver, enabled: enabled, udid: udid)
    }

    // MARK: - 表示の設定（アクセシビリティの確認によく使うもの）

    public func setContentSize(udid: String, _ size: ContentSizeCategory) async throws {
        try await run(["ui", udid, "content_size", size.rawValue])
    }

    public func contentSize(udid: String) async throws -> ContentSizeCategory? {
        let data = try await run(["ui", udid, "content_size"])
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ContentSizeCategory(rawValue: text)
    }

    public func setAppearance(udid: String, dark: Bool) async throws {
        try await run(["ui", udid, "appearance", dark ? "dark" : "light"])
    }

    /// 位置情報を決める。`nil` なら、疑似の位置を消す。
    public func setLocation(udid: String, to location: SimulatedLocation?) async throws {
        switch location {
        case .none: try await run(["location", udid, "clear"])
        case let .coordinate(latitude, longitude): try await run(["location", udid, "set", "\(latitude),\(longitude)"])
        case .scenario(let name): try await run(["location", udid, "run", name])
        }
    }

    /// 地点の並びを、速さと更新の間隔で通る（`simctl location start`）。2 地点以上が要る。
    public func startRoute(udid: String, points: [RoutePoint], speed: Double, interval: Double) async throws {
        var arguments = ["location", udid, "start", "--speed=\(max(speed, 0.1))", "--interval=\(max(interval, 0.1))"]
        arguments += points.map { "\($0.latitude),\($0.longitude)" }
        try await run(arguments)
    }

    /// これから起動するアプリすべてにカメラの dylib を差し込む（すでに動いているアプリは起動し直すまで変わらない）。
    public func enableCameraInjection(udid: String) async throws {
        let agent = try await SimulatorHelpers.cameraAgent()
        try await run(["spawn", udid, "launchctl", "setenv", "DYLD_INSERT_LIBRARIES", agent.path])
    }

    public func disableCameraInjection(udid: String) async throws {
        try await run(["spawn", udid, "launchctl", "unsetenv", "DYLD_INSERT_LIBRARIES"])
    }

    public func setIncreaseContrast(udid: String, enabled: Bool) async throws {
        try await run(["ui", udid, "increase_contrast", enabled ? "enabled" : "disabled"])
    }
}

/// 子プロセスの標準出力と標準エラーを、別スレッドから安全に貯める。
/// 出力が大きいとパイプが詰まるので、終わりを待たずに読み続ける。
final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var outputData = Data()
    private var errorData = Data()
    private let outputPipe = Pipe()
    private let errorPipe = Pipe()

    var output: Data {
        lock.withLock { outputData }
    }

    var error: Data {
        lock.withLock { errorData }
    }

    /// プロセスの標準出力と標準エラーをつなぎ、読み始める。`process.run()` の前に作る。
    init(process: Process) {
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.lock.withLock { self?.outputData.append(data) }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.lock.withLock { self?.errorData.append(data) }
        }
    }

    /// プロセスが終わったら呼ぶ。読み残しを読み切る。
    func drain() {
        outputPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let error = errorPipe.fileHandleForReading.readDataToEndOfFile()
        lock.withLock {
            outputData.append(output)
            errorData.append(error)
        }
    }
}

/// シミュレーターに入っているアプリ。
public struct InstalledApp: Sendable, Hashable, Codable, Identifiable {
    public var bundleID: String
    public var displayName: String
    public var isUserApp: Bool
    public var dataContainer: String?
    /// アプリのバンドル（.app）のフォルダ。大きさを測るのに使う。
    public var bundlePath: String?
    public var groupContainers: [String: String]

    public var id: String {
        bundleID
    }

    init(bundleID: String, info: [String: Any]) {
        self.bundleID = bundleID
        displayName = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID
        isUserApp = (info["ApplicationType"] as? String) == "User"
        dataContainer = (info["DataContainer"] as? String).map(Self.path)
        bundlePath = (info["Path"] as? String).map(Self.path)
        groupContainers = (info["GroupContainers"] as? [String: String] ?? [:]).mapValues(Self.path)
    }

    public init(
        bundleID: String,
        displayName: String,
        isUserApp: Bool,
        dataContainer: String?,
        bundlePath: String? = nil,
        groupContainers: [String: String] = [:]
    ) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.isUserApp = isUserApp
        self.dataContainer = dataContainer
        self.bundlePath = bundlePath
        self.groupContainers = groupContainers
    }

    /// listapps は file:// の URL で返す。
    static func path(_ value: String) -> String {
        URL(string: value)?.path ?? value
    }
}

/// Dynamic Type の大きさ。`simctl ui content_size` の値。
public enum ContentSizeCategory: String, Sendable, CaseIterable, Codable {
    case extraSmall = "extra-small"
    case small
    case medium
    case large
    case extraLarge = "extra-large"
    case extraExtraLarge = "extra-extra-large"
    case extraExtraExtraLarge = "extra-extra-extra-large"
    case accessibilityMedium = "accessibility-medium"
    case accessibilityLarge = "accessibility-large"
    case accessibilityExtraLarge = "accessibility-extra-large"
    case accessibilityExtraExtraLarge = "accessibility-extra-extra-large"
    case accessibilityExtraExtraExtraLarge = "accessibility-extra-extra-extra-large"

    /// 標準（large）より大きいか。
    public var isLargerThanDefault: Bool {
        let all = Self.allCases
        return all.firstIndex(of: self)! > all.firstIndex(of: .large)!
    }

    public var shortName: String {
        switch self {
        case .extraSmall: "XS"
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        case .extraLarge: "XL"
        case .extraExtraLarge: "XXL"
        case .extraExtraExtraLarge: "XXXL"
        case .accessibilityMedium: "AX1"
        case .accessibilityLarge: "AX2"
        case .accessibilityExtraLarge: "AX3"
        case .accessibilityExtraExtraLarge: "AX4"
        case .accessibilityExtraExtraExtraLarge: "AX5"
        }
    }
}

/// シミュレーターに与える位置情報。座標を 1 点に決めるか、動きのシナリオ（City Run など）を走らせる。
public enum SimulatedLocation: Sendable, Hashable {
    case coordinate(latitude: Double, longitude: Double)
    case scenario(String)

    /// 選べる位置の一覧。`simctl location list` のシナリオと、確かめによく使う都市（日本の主な都市と San Francisco）。
    public static let presets: [(title: String, location: SimulatedLocation)] = [
        ("Tokyo", .coordinate(latitude: 35.6812, longitude: 139.7671)),
        ("Osaka", .coordinate(latitude: 34.6937, longitude: 135.5023)),
        ("Nagoya", .coordinate(latitude: 35.1815, longitude: 136.9066)),
        ("Sapporo", .coordinate(latitude: 43.0621, longitude: 141.3544)),
        ("Fukuoka", .coordinate(latitude: 33.5902, longitude: 130.4017)),
        ("Naha", .coordinate(latitude: 26.2124, longitude: 127.6809)),
        ("San Francisco", .coordinate(latitude: 37.7749, longitude: -122.4194)),
        ("City Run", .scenario("City Run")),
        ("City Bicycle Ride", .scenario("City Bicycle Ride")),
        ("Freeway Drive", .scenario("Freeway Drive")),
        ("Apple", .scenario("Apple"))
    ]
}
