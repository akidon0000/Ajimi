import AXSimCore
import Foundation

/// 端末の一覧（「シミュレーターを管理」）で使う、端末ごとのアプリと、名前の変更。
extension AppModel {
    /// 端末ごとに、入っているユーザーのアプリを読む。端末が多くても待たないように、並べて読む。
    /// 読めなかった端末は、アプリが無いものとして出す。
    func loadDeviceApps() async {
        let list = devices
        let simctl = simctl
        let apps = await withTaskGroup(of: (String, [InstalledApp]).self) { group in
            for device in list {
                group.addTask {
                    await (device.udid, simctl.userApps(udid: device.udid, booted: device.isBooted))
                }
            }
            var result = [String: [InstalledApp]]()
            for await (udid, installed) in group {
                result[udid] = installed
            }
            return result
        }
        deviceApps = apps
    }

    /// 端末の名前を変える。空の名前は受け付けない。
    func renameDevice(udid: String, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await simctl.rename(udid: udid, name: trimmed)
            Self.all.forEach { $0.checkDevices() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func duplicate(_ device: SimulatorDevice) async {
        do {
            try await simctl.clone(udid: device.udid, name: String(localized: "\(device.name) copy"))
            Self.all.forEach { $0.checkDevices() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ device: SimulatorDevice) async {
        do {
            if device.isBooted {
                try await simctl.shutdown(udid: device.udid)
            }
            try await simctl.delete(udid: device.udid)
            Self.all.forEach { $0.checkDevices() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
