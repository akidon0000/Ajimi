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
        try waitUntilSettled(udid: device.udid)
        return device.udid
    }

    /// 消去した直後の端末は、`bootstatus` が終わったあとも、壁紙やウィジェットを作る処理で CPU を何コアも使い続ける。
    /// その間に渡すと画面が動かないので、落ち着くまで待つ。上限まで待っても落ち着かなければ、そのまま渡す。
    private static func waitUntilSettled(udid: String) throws {
        let deadline = Date().addingTimeInterval(150)
        var quiet = 0
        while Date() < deadline {
            quiet = try cpuPercent(udid: udid) < 50 ? quiet + 1 : 0
            if quiet >= 3 { return }
            Thread.sleep(forTimeInterval: 2)
        }
        print("端末が落ち着くのを待ちきれなかった: \(udid)")
    }

    /// 端末の中で動いているプロセスの CPU 使用率の合計（1 コアが 100）
    private static func cpuPercent(udid: String) throws -> Double {
        let output = try shell("/bin/ps", ["-Axo", "pid=,ppid=,pcpu=,args="])
        let rows = String(decoding: output, as: UTF8.self).split(separator: "\n").map {
            $0.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        }.filter { $0.count == 4 }
        guard let launchd = rows.first(where: { $0[3].hasPrefix("launchd_sim") && $0[3].contains(udid) })?[0] else {
            throw ShellError(description: "端末が起動していない: \(udid)")
        }
        return rows.filter { $0[1] == launchd }.compactMap { Double($0[2]) }.reduce(0, +)
    }
}
