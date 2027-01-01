import Foundation

/// Simulator を使うために、まだ足りないもの
public enum SetupNeed: Equatable, Sendable {
    case xcode
    /// Xcode はあるが、まだ動かせない。一度も開いていないと、ライセンスの同意や部品が足りない
    case openXcode(String)
    case iOS
    case device(type: String, runtime: String)
}

/// 足りないものを調べて、入れる。入れる前に、必ず利用者に聞く
public struct SetupCheck: Sendable {
    private let command: any CommandRunning
    public init(command: any CommandRunning = Command()) { self.command = command }

    /// `hasXcode` は、/Applications などに使える Xcode があるか
    public func need(hasXcode: Bool) async -> SetupNeed? {
        guard hasXcode else { return .xcode }
        struct Runtimes: Decodable {
            struct Runtime: Decodable {
                struct DeviceType: Decodable { let identifier: String, productFamily: String? }
                let identifier: String, version: String, isAvailable: Bool, supportedDeviceTypes: [DeviceType]?
            }
            let runtimes: [Runtime]
        }
        // xcodebuild -checkFirstLaunchStatus は、使えている Mac でも「済んでいない」と答えることがあるので、実際に動かしてみる
        let found: Runtimes
        let devices: [Device]
        do {
            found = try JSONDecoder().decode(Runtimes.self, from: await command.run("/usr/bin/xcrun", ["simctl", "list", "runtimes", "--json"]))
            devices = try await Simulator(command: command).devices()
        } catch { return .openXcode(error.localizedDescription) }
        let usable = found.runtimes.filter { $0.isAvailable && $0.identifier.contains("SimRuntime.iOS-") }
            .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
        if usable.isEmpty { return .iOS }
        guard devices.isEmpty else { return nil }
        for runtime in usable {
            if let type = runtime.supportedDeviceTypes?.first(where: { $0.productFamily == "iPhone" }) { return .device(type: type.identifier, runtime: runtime.identifier) }
        }
        return .iOS
    }

    /// 使っている Xcode に合う iOS の Simulator を入れる。数 GB あり、時間がかかる
    public func installIOS() async throws { _ = try await command.run("/usr/bin/xcrun", ["xcodebuild", "-downloadPlatform", "iOS"]) }

    public func createDevice(type: String, runtime: String) async throws { _ = try await command.run("/usr/bin/xcrun", ["simctl", "create", "iPhone", type, runtime]) }
}
