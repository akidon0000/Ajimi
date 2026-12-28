import Foundation

/// 端末を、次の人に貸せる状態にする。前の人のデータを消し、起動とアプリの導入まで済ませる（ADR 0023）。
enum DevicePreparer {
    /// どこかで失敗したら投げる。消去できなかった端末を、貸せる状態として返さない。戻り値は UDID。
    static func prepare(deviceName: String, deviceType: String?, appPath: String?) throws -> String {
        let device = try DeviceCatalog.dedicatedDevice(name: deviceName, deviceType: deviceType)
        if !device.isShutdown {
            // 停止の途中だと失敗することがある。止まっていなければ、次の erase が失敗して分かる
            _ = try? simctl(["shutdown", device.udid])
        }
        try simctl(["erase", device.udid])
        try DeviceCatalog.useEnglishKeyboard(DeviceCatalog.device(udid: device.udid))
        try simctl(["boot", device.udid])
        try simctl(["bootstatus", device.udid])
        if let appPath {
            try simctl(["install", device.udid, appPath])
        }
        return device.udid
    }
}
