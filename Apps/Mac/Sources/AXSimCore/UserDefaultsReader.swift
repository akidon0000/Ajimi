import Foundation

/// UserDefaults の 1 ドメイン（アプリ本体、または App Group）。
public struct DefaultsDomain: Sendable, Hashable, Identifiable {
    public enum Source: String, Sendable {
        /// cfprefsd から読んだ今の値
        case live
        /// plist ファイルから読んだ値（書き出されるまで少し遅れる）
        case file
    }

    public var name: String
    public var values: [String: PlistValue]
    public var source: Source
    public var path: String?

    public var id: String {
        name
    }
}

public enum UserDefaultsReader {
    /// アプリ本体のドメインと、App Group のドメインを読む。
    /// アプリがエージェント付きで動いていれば今の値を、そうでなければ plist ファイルを読む。
    public static func read(udid: String, app: InstalledApp, simctl: Simctl = Simctl()) async -> [DefaultsDomain] {
        var domains = [DefaultsDomain]()
        let appPlist = app.dataContainer.map { "\($0)/Library/Preferences/\(app.bundleID).plist" }
        if let dump = try? await AgentDump.request(udid: udid, app: app, simctl: simctl, timeout: .seconds(1)) {
            domains.append(DefaultsDomain(name: app.bundleID, values: dump.defaults, source: .live, path: appPlist))
        } else if let appPlist {
            domains.append(DefaultsDomain(name: app.bundleID, values: readFile(appPlist), source: .file, path: appPlist))
        }
        for (group, container) in app.groupContainers.sorted(by: { $0.key < $1.key }) {
            let path = "\(container)/Library/Preferences/\(group).plist"
            guard FileManager.default.fileExists(atPath: path) else { continue }
            domains.append(DefaultsDomain(name: group, values: readFile(path), source: .file, path: path))
        }
        return domains
    }

    static func readFile(_ path: String) -> [String: PlistValue] {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              case let .dictionary(values) = PlistValue(plist: object) else { return [:] }
        return values
    }
}
