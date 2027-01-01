import Foundation

/// アプリに入れたエージェントが書き出した内容（ax-simulator の ADR 0007）。
public struct AgentDump: Sendable {
    public var keychain: [KeychainItem]
    public var defaults: [String: PlistValue]
    /// 今の画面の UIViewController。根から、見えているものまで。
    public var viewControllers: [ViewControllerInfo]
    /// アプリが Realm を使っていれば、その中身。
    public var realm: RealmContents?

    public struct ViewControllerInfo: Sendable, Hashable {
        public var className: String
        public var title: String

        /// Swift の総称型のクラス名（_TtGC7SwiftUI19UIHostingController…）を読める形にする。
        public var readableClassName: String {
            SwiftNames.demangle(className)
        }
    }

    public struct RealmContents: Sendable {
        public var path: String
        public var classes: [RealmClass]
        public var error: String?
    }

    public struct RealmClass: Sendable, Identifiable {
        public var name: String
        public var count: Int
        public var rows: [PlistValue]

        public var id: String {
            name
        }
    }

    static let notification = "dev.akidon0000.axsim.dump"

    /// エージェントに書き出しを頼み、書き終わるまで待つ。応えなければ agentNotRunning。
    public static func request(udid: String, app: InstalledApp, simctl: Simctl, timeout: Duration) async throws -> AgentDump {
        guard let container = app.dataContainer else { throw KeychainReaderError.noDataContainer }
        let path = "\(container)/tmp/dev.akidon0000.axsim/dump.json"
        let previous = modificationDate(path)
        try await simctl.postNotification(udid: udid, name: notification)
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if let date = modificationDate(path), date != previous {
                return try parse(path: path)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw KeychainReaderError.agentNotRunning(bundleID: app.bundleID)
    }

    static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    static func parse(path: String) throws -> AgentDump {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return parse(payload: payload)
    }

    static func parse(payload: [String: Any]) -> AgentDump {
        var defaults = [String: PlistValue]()
        if let object = payload["defaults"], case let .dictionary(values) = PlistValue(tagged: object) {
            defaults = values
        }
        let controllers = (payload["viewControllers"] as? [[String: Any]] ?? []).map { entry in
            ViewControllerInfo(className: entry["class"] as? String ?? "", title: entry["title"] as? String ?? "")
        }
        var realm: RealmContents?
        if let object = payload["realm"] as? [String: Any] {
            let classes = (object["classes"] as? [String: [String: Any]] ?? [:]).map { name, info in
                RealmClass(
                    name: name,
                    count: (info["count"] as? NSNumber)?.intValue ?? 0,
                    rows: (info["rows"] as? [Any] ?? []).map(PlistValue.init(tagged:))
                )
            }.sorted { $0.name < $1.name }
            realm = RealmContents(path: object["path"] as? String ?? "", classes: classes, error: object["error"] as? String)
        }
        return AgentDump(
            keychain: KeychainReader.parse(items: payload["keychain"] as? [[String: Any]] ?? []),
            defaults: defaults,
            viewControllers: controllers,
            realm: realm
        )
    }
}

/// Swift の名前の読み替え。libswiftCore の swift_demangle を使う。
public enum SwiftNames {
    private typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?

    public static func demangle(_ name: String) -> String {
        guard name.hasPrefix("_Tt") || name.hasPrefix("$s"),
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle") else { return name }
        let function = unsafeBitCast(symbol, to: Demangle.self)
        return name.withCString { pointer in
            guard let result = function(pointer, strlen(pointer), nil, nil, 0) else { return name }
            defer { free(result) }
            return String(cString: result)
        }
    }
}
