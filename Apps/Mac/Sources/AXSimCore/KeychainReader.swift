import Foundation

/// Keychain の 1 項目。
public struct KeychainItem: Sendable, Hashable, Identifiable {
    public var id: String
    public var itemClass: String
    public var attributes: [String: PlistValue]
    public var data: PlistValue?
    public var status: Int32?

    /// 一覧に出す名前。サービス名、アカウント、ラベルの順に探す。
    public var title: String {
        for key in ["svce", "srvr", "labl", "acct"] {
            if case let .string(value)? = attributes[key], !value.isEmpty {
                return value
            }
        }
        return itemClassName
    }

    public var account: String? {
        if case let .string(value)? = attributes["acct"] {
            return value
        }
        return nil
    }

    public var accessGroup: String? {
        if case let .string(value)? = attributes["agrp"] {
            return value
        }
        return nil
    }

    public var itemClassName: String {
        switch itemClass {
        case "genp": "Generic Password"
        case "inet": "Internet Password"
        case "keys": "Key"
        case "cert": "Certificate"
        case "idnt": "Identity"
        default: itemClass
        }
    }
}

public enum KeychainReaderError: LocalizedError, Sendable {
    case agentNotRunning(bundleID: String)
    case noDataContainer

    public var errorDescription: String? {
        switch self {
        case let .agentNotRunning(bundleID):
            "\(bundleID) は Inject されていません。「Inject して起動」で起動し直してから読み直してください。"
        case .noDataContainer:
            "アプリのデータコンテナが見つかりません。"
        }
    }
}

/// Keychain はアプリの権限でしか読めないので、エージェントを入れて起動したアプリから書き出してもらう。
public enum KeychainReader {
    /// エージェントを入れてアプリを起動し直す。
    public static func launchWithAgent(udid: String, bundleID: String, simctl: Simctl = Simctl()) async throws {
        let agent = try await SimulatorHelpers.agent()
        try await simctl.launch(udid: udid, bundleID: bundleID, environment: ["DYLD_INSERT_LIBRARIES": agent.path])
    }

    public static func read(udid: String, app: InstalledApp, simctl: Simctl = Simctl()) async throws -> [KeychainItem] {
        try await AgentDump.request(udid: udid, app: app, simctl: simctl, timeout: .seconds(3)).keychain
    }

    static func parse(items: [[String: Any]]) -> [KeychainItem] {
        items.enumerated().map { index, entry in
            let attributes = (entry["attributes"] as? [String: Any] ?? [:]).mapValues(PlistValue.init(tagged:))
            return KeychainItem(
                id: "\(index)",
                itemClass: entry["class"] as? String ?? "",
                attributes: attributes,
                data: entry["data"].map(PlistValue.init(tagged:)),
                status: (entry["status"] as? NSNumber)?.int32Value
            )
        }
    }
}
