import Foundation

public struct Device: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let osVersion: String
    public let isBooted: Bool

    public init(id: String, name: String, osVersion: String, isBooted: Bool) {
        self.id = id
        self.name = name
        self.osVersion = osVersion
        self.isBooted = isBooted
    }

    /// アプリが求める OS を満たすか
    public func supports(_ app: AppBundle) -> Bool { osVersion.compare(app.minimumOS, options: .numeric) != .orderedAscending }
}

/// `xcrun simctl` で、この Mac の Simulator を動かす
public struct Simulator: Sendable {
    private let command: any CommandRunning
    private let fileExists: @Sendable (String) -> Bool

    public init(command: any CommandRunning = Command(), fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.command = command
        self.fileExists = fileExists
    }

    /// 使える iPhone と iPad。OS の新しい順
    public func devices() async throws -> [Device] {
        struct List: Decodable {
            struct Item: Decodable { let udid: String, name: String, state: String }
            let devices: [String: [Item]]
        }
        let data: Data
        do { data = try await simctl("list", "devices", "available", "--json") } catch {
            throw AjimiError("Simulator を使えません。Xcode を入れて、一度起動してください。\n\(error.localizedDescription)")
        }
        return try JSONDecoder().decode(List.self, from: data).devices
            .flatMap { runtime, items -> [Device] in
                guard let match = runtime.firstMatch(of: /SimRuntime\.iOS-([0-9-]+)$/) else { return [] }
                let version = match.1.replacingOccurrences(of: "-", with: ".")
                return items.map { Device(id: $0.udid, name: $0.name, osVersion: version, isBooted: $0.state == "Booted") }
            }
            .sorted {
                let order = $0.osVersion.compare($1.osVersion, options: .numeric)
                return order == .orderedSame ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : order == .orderedDescending
            }
    }

    /// アプリを入れる先。開いている端末があれば、その全部。無ければ 1 台を選ぶ。
    /// 自分で選ぶときは、サーバーが貸し出しに使う端末（WebIOSSim）を使わない
    public static func targets(from devices: [Device], open: [String], preferred: String?, minimumOS: String) throws -> [Device] {
        let opened = open.compactMap { id in devices.first { $0.id == id } }
        if !opened.isEmpty { return opened }
        return [try choose(from: devices.filter { !$0.name.hasPrefix("WebIOSSim") }, preferred: preferred, minimumOS: minimumOS)]
    }

    /// 前に選んだもの、起動中のもの、一番新しい iPhone の順に選ぶ。アプリが求める OS より古いものは選ばない
    public static func choose(from devices: [Device], preferred: String?, minimumOS: String) throws -> Device {
        let usable = devices.filter { $0.osVersion.compare(minimumOS, options: .numeric) != .orderedAscending }
        guard let device = usable.first(where: { $0.id == preferred })
            ?? usable.first(where: \.isBooted)
            ?? usable.first(where: { $0.name.hasPrefix("iPhone") })
            ?? usable.first
        else { throw AjimiError("iOS \(minimumOS) 以上の Simulator がありません。Xcode の設定の Components から入れてください。") }
        return device
    }

    /// 起動を始める。使えるようになるのは待たない
    public func startBooting(_ device: Device) async throws {
        // 一覧を読んだあとに起動されていると失敗するが、次の waitUntilBooted が起動もするので、ここでは気にしない
        if !device.isBooted { _ = try? await simctl("boot", device.id) }
    }

    /// 起動していなければ起動し、使えるようになるまで待つ
    public func waitUntilBooted(_ device: Device) async throws { _ = try await simctl("bootstatus", device.id, "-b") }

    /// 画面を前に出す。Xcode 27 からは Simulator.app の代わりに Device Hub があるので、使っている Xcode に入っているほうを開く
    public func show(_ device: Device) async throws {
        let developer = String(decoding: try await command.run("/usr/bin/xcode-select", ["-p"]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let simulatorApp = "\(developer)/Applications/Simulator.app"
        if fileExists(simulatorApp) {
            _ = try await command.run("/usr/bin/open", ["-a", simulatorApp, "--args", "-CurrentDeviceUDID", device.id])
        } else {
            _ = try await command.run("/usr/bin/open", ["devices://device/open?id=\(device.id)"])
        }
    }

    public func install(_ app: AppBundle, on device: Device) async throws { _ = try await simctl("install", device.id, app.url.path) }

    public func launch(_ app: AppBundle, on device: Device) async throws {
        _ = try await simctl("launch", "--terminate-running-process", device.id, app.identifier)
    }

    private func simctl(_ arguments: String...) async throws -> Data { try await command.run("/usr/bin/xcrun", ["simctl"] + arguments) }
}
