import AXSimCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// MCP のツールの中身。セッション（要素の ID を覚えている）を端末ごとに持ち回す。
final class ToolContext: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions = [String: SimulatorSession]()
    private var inputs = [String: TouchInput]()
    let simctl = Simctl()

    func service() throws -> SimulatorService {
        try SimulatorService.shared.get()
    }

    /// udid が無ければ、起動中の最初の iOS シミュレーター。
    func resolveUDID(_ arguments: [String: Any]) throws -> String {
        if let udid = arguments.optionalString("udid"), !udid.isEmpty {
            return udid
        }
        guard let booted = try service().devices().first(where: { $0.isBooted && $0.isIOS }) else {
            throw MCPArgumentError.invalid("起動中の iOS シミュレーターがありません。boot_simulator で起動してください。")
        }
        return booted.udid
    }

    /// 指の操作の口。新しくつないだ口は、dtuhidd がセッションを始めるまでの操作をまとめて流してしまうので、
    /// 最初の操作から届くよう、つないだ口の準備ができるまで待ってから返す（2 回目からはすぐ返る）。
    func touchInput(_ arguments: [String: Any]) throws -> TouchInput {
        let input = try input(arguments)
        try input.prepareTouch()
        return input
    }

    func buttonInput(_ arguments: [String: Any]) throws -> TouchInput {
        let input = try input(arguments)
        try input.prepareButtons()
        return input
    }

    func keyboardInput(_ arguments: [String: Any]) throws -> TouchInput {
        let input = try input(arguments)
        try input.prepareKeyboard()
        return input
    }

    func input(_ arguments: [String: Any]) throws -> TouchInput {
        let session = try session(arguments)
        if let existing = lock.withLock({ inputs[session.device.udid] }) {
            return existing
        }
        let input = try TouchInput(session: session)
        lock.withLock { inputs[session.device.udid] = input }
        return input
    }

    /// 画面の大きさ（ポイント）。ツリーの根の大きさを使う。
    func screenSize(_ arguments: [String: Any]) async throws -> CGSize {
        try await session(arguments).snapshotRecovering(simctl: simctl).screenSize
    }

    func session(_ arguments: [String: Any]) throws -> SimulatorSession {
        let udid = try resolveUDID(arguments)
        if let existing = lock.withLock({ sessions[udid] }) {
            return existing
        }
        let session = try SimulatorSession(udid: udid, service: service())
        lock.withLock { sessions[udid] = session }
        return session
    }

    func app(udid: String, bundleID: String) async throws -> InstalledApp {
        guard let app = try await simctl.installedApps(udid: udid).first(where: { $0.bundleID == bundleID }) else {
            throw MCPArgumentError.invalid("\(bundleID) はこのシミュレーターに入っていません。")
        }
        return app
    }
}

enum Tools {
    static var udid: [String: Any] { ["type": "string", "description": "シミュレーターの UDID。省略すると起動中の最初の iOS シミュレーター"] }
    static var elementID: [String: Any] { ["type": "string", "description": "要素の ID（get_voiceover_order / get_accessibility_tree が返す id）"] }
    static var language: [String: Any] { ["type": "string", "enum": ["ja", "en"], "description": "読み上げ文と警告の言語。省略時は macOS の言語"] }

    static func all(context: ToolContext) -> [MCPTool] {
        [
            listSimulators(context), bootSimulator(context), listApps(context), launchApp(context),
            voiceOverOrder(context), accessibilityTree(context), audit(context), dynamicType(context), describePoint(context),
            activate(context), performAction(context), setValue(context), screenshot(context),
            userDefaults(context), keychain(context), displaySettings(context), voiceOver(context), accessibilitySettings(context), showInApp(context),
            tap(context), swipe(context), longPress(context), pressButton(context), typeText(context), pressKey(context), voiceOverGesture(context),
            databases(context), screenInfo(context)
        ]
    }

    static func language(_ arguments: [String: Any]) -> OutputLanguage {
        arguments.optionalString("language").flatMap(OutputLanguage.init(rawValue:)) ?? .preferred
    }

    // MARK: - 端末とアプリ

    static func listSimulators(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "list_simulators",
            description: "シミュレーターの一覧（起動中が先頭）。",
            properties: ["include_shutdown": ["type": "boolean", "description": "止まっている端末も含める（既定 true）"]],
            required: []
        ) { arguments in
            let includeShutdown = arguments.bool("include_shutdown") ?? true
            let devices = try context.service().devices().filter { includeShutdown || $0.isBooted }
            return [.json(devices.map { ["udid": $0.udid, "name": $0.name, "runtime": $0.runtimeName, "state": $0.state] })]
        }
    }

    static func bootSimulator(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "boot_simulator",
            description: "シミュレーターを起動し、起動しきるまで待つ。",
            properties: ["udid": udid],
            required: ["udid"]
        ) { arguments in
            let udid = try arguments.string("udid")
            try await context.simctl.boot(udid: udid)
            return [.text("booted \(udid)")]
        }
    }

    static func listApps(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "list_apps",
            description: "シミュレーターに入っているアプリ（ユーザーのアプリが先頭）。",
            properties: ["udid": udid, "user_only": ["type": "boolean", "description": "ユーザーのアプリだけ（既定 true）"]],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let userOnly = arguments.bool("user_only") ?? true
            let apps = try await context.simctl.installedApps(udid: udid).filter { !userOnly || $0.isUserApp }
            return [.json(apps.map { ["bundle_id": $0.bundleID, "name": $0.displayName, "user_app": $0.isUserApp] })]
        }
    }

    static func launchApp(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "launch_app",
            description: "アプリを起動し直す。with_agent を true にすると Keychain を読むためのエージェントを入れて起動する。",
            properties: ["udid": udid, "bundle_id": ["type": "string"], "with_agent": ["type": "boolean"]],
            required: ["bundle_id"]
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let bundleID = try arguments.string("bundle_id")
            if arguments.bool("with_agent") ?? false {
                try await KeychainReader.launchWithAgent(udid: udid, bundleID: bundleID, simctl: context.simctl)
            } else {
                try await context.simctl.launch(udid: udid, bundleID: bundleID)
            }
            return [.text("launched \(bundleID)")]
        }
    }
}
