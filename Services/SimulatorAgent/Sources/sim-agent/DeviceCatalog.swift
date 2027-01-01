import Foundation

/// セッション用の端末を選ぶ・作る・整える。専用の端末（名前 `WebIOSSim iPhone 17 Pro #1` など。Session Manager が決める）を使い回す（ADR 0008、0011）。
enum DeviceCatalog {
    static let dedicatedName = "WebIOSSim"
    static let defaultDeviceType = "iPhone 17 Pro"

    struct Device: Decodable {
        var udid: String
        var name: String
        var state: String
        var isAvailable: Bool
        var dataPath: String?

        var booted: Bool { state == "Booted" }
        var isShutdown: Bool { state == "Shutdown" }
    }

    private struct DeviceList: Decodable {
        var devices: [String: [Device]]
    }

    private struct RuntimeList: Decodable {
        struct DeviceType: Decodable {
            var identifier: String
            var name: String
            var productFamily: String
        }

        struct Runtime: Decodable {
            var identifier: String
            var version: String
            var isAvailable: Bool
            var supportedDeviceTypes: [DeviceType]
        }

        var runtimes: [Runtime]
    }

    private static func devices() throws -> [Device] {
        Array(try JSONDecoder().decode(DeviceList.self, from: simctl(["list", "devices", "-j"])).devices.values.joined())
    }

    static func device(udid: String) throws -> Device {
        guard let found = try devices().first(where: { $0.udid == udid }) else {
            throw ShellError(description: "端末が見つからない: \(udid)")
        }
        return found
    }

    /// 専用の端末。なければ作る。`name` は省略すると `WebIOSSim`。`deviceType` は「iPhone 17 Pro」のような名前（省略可）。
    static func dedicatedDevice(name: String?, deviceType: String?) throws -> Device {
        let name = name ?? dedicatedName
        if let found = try devices().first(where: { $0.name == name && $0.isAvailable }) {
            return found
        }
        let runtimes = try JSONDecoder().decode(RuntimeList.self, from: simctl(["list", "runtimes", "-j"])).runtimes
        var ios = runtimes.filter { $0.isAvailable && $0.identifier.contains("SimRuntime.iOS") }
        // 環境変数 WIS_RUNTIME（例: iOS-27-0）で OS を指定できる。なければ一番新しいもの。
        if let wanted = ProcessInfo.processInfo.environment["WIS_RUNTIME"], !wanted.isEmpty {
            ios = ios.filter { $0.identifier.contains(wanted) }
        }
        // 機種は iPhone 17 Pro に固定する（ADR 0011）。一覧の先頭を黙って使うと、iPhone Duo のような 2 画面の端末に当たる。
        // その機種に対応した、いちばん新しい OS を使う（iOS 27.1 のように、特定の機種しか入っていない OS がある）。
        let wanted = deviceType ?? defaultDeviceType
        let supporting = ios.filter { runtime in
            runtime.supportedDeviceTypes.contains { $0.productFamily == "iPhone" && $0.name == wanted }
        }
        guard let runtime = supporting.max(by: { $0.version.compare($1.version, options: .numeric) == .orderedAscending }),
              let type = runtime.supportedDeviceTypes.first(where: { $0.productFamily == "iPhone" && $0.name == wanted }) else {
            throw ShellError(description: "機種「\(wanted)」に対応した iOS ランタイムが見つからない（DEVICE_TYPE で機種を、WIS_RUNTIME で OS を変えられる）")
        }
        let output = try simctl(["create", name, type.identifier, runtime.identifier])
        let udid = String(data: output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return try device(udid: udid)
    }

    // MARK: - キーボード

    static let englishKeyboard = "en_US@sw=QWERTY;hw=Automatic"

    /// 端末のキーボードを英語（QWERTY）だけにする（ADR 0009）。
    /// 日本語のキーボードが入っていると、送った英字が変換待ちに入り、スペースが変換キーとして食われる。
    /// 日本語は参加者のブラウザで確定させてから、ペーストで入れる。
    /// キーボードは端末の起動時に読まれるので、書き換えが要るときは止めてから書く。
    static func useEnglishKeyboard(_ device: Device) throws {
        guard let dataPath = device.dataPath else { return }
        let url = URL(fileURLWithPath: dataPath).appendingPathComponent("Library/Preferences/.GlobalPreferences.plist")
        var preferences: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let existing = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            preferences = existing
        }
        // 消去した後の初回起動で、iOS が「en_JP」と絵文字に書き換える。どちらも英字を変換しないので、そのまま使う。
        // ここで書き直すと、準備の済んだ端末を渡すときに起動し直してしまう（ADR 0023）
        if let keyboards = preferences["AppleKeyboards"] as? [String], keyboards.contains(where: { $0.hasPrefix("en_") }),
           keyboards.allSatisfy({ $0.hasPrefix("en_") || $0.hasPrefix("emoji@") }) { return }
        if try self.device(udid: device.udid).booted {
            try simctl(["shutdown", device.udid])
        }
        preferences["AppleKeyboards"] = [englishKeyboard]
        preferences["ApplePasscodeKeyboards"] = [englishKeyboard]
        preferences["AppleKeyboardsExpanded"] = 1
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: preferences, format: .binary, options: 0).write(to: url)
    }
}
