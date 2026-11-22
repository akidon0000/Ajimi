import Foundation

/// セッション用の端末を選ぶ・作る・整える。専用の端末（名前 `WebIOSSim`）を 1 台使い回す（ADR 0008）。
enum DeviceCatalog {
    static let dedicatedName = "WebIOSSim"

    struct Device: Decodable {
        var udid: String
        var name: String
        var state: String
        var isAvailable: Bool
        var dataPath: String?

        var booted: Bool { state == "Booted" }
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

    /// 専用の端末。なければ作る。`deviceType` は「iPhone 17 Pro」のような名前（省略可）。
    static func dedicatedDevice(deviceType: String?) throws -> Device {
        if let found = try devices().first(where: { $0.name == dedicatedName && $0.isAvailable }) {
            return found
        }
        let runtimes = try JSONDecoder().decode(RuntimeList.self, from: simctl(["list", "runtimes", "-j"])).runtimes
        var ios = runtimes.filter { $0.isAvailable && $0.identifier.contains("SimRuntime.iOS") }
        // 環境変数 WIS_RUNTIME（例: iOS-27-0）で OS を指定できる。なければ一番新しいもの。
        if let wanted = ProcessInfo.processInfo.environment["WIS_RUNTIME"], !wanted.isEmpty {
            ios = ios.filter { $0.identifier.contains(wanted) }
        }
        guard let runtime = ios.max(by: { $0.version.compare($1.version, options: .numeric) == .orderedAscending }) else {
            throw ShellError(description: "使える iOS ランタイムが見つからない")
        }
        let iPhones = runtime.supportedDeviceTypes.filter { $0.productFamily == "iPhone" }
        // 指定がなければ、そのランタイムの標準の iPhone（一覧の先頭）
        guard let type = iPhones.first(where: { $0.name == deviceType }) ?? iPhones.first else {
            throw ShellError(description: "\(runtime.identifier) で使える iPhone の機種がない")
        }
        let output = try simctl(["create", dedicatedName, type.identifier, runtime.identifier])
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
        if preferences["AppleKeyboards"] as? [String] == [englishKeyboard] { return }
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
