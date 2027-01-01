import AXSimCore
import Foundation

/// 経路の再生。`simctl location start` に任せるものと、Ajimi が地点ごとの秒数で移すものがある。
extension AppModel {
    var isPlayingRoute: Bool {
        playingRoute != nil
    }

    func playRoute(_ route: LocationRoute) {
        guard let device = selectedDevice, device.isBooted else { return }
        guard route.points.count >= 2 else {
            errorMessage = String(localized: "A route needs at least two points.")
            return
        }
        stopRoute()
        simulatedLocation = nil
        playingRoute = route
        let udid = device.udid
        routeTask = Task { [weak self] in
            repeat {
                guard await self?.playRouteOnce(route, udid: udid) == true else { return }
            } while route.repeats && !Task.isCancelled
            if !Task.isCancelled {
                self?.playingRoute = nil
            }
        }
    }

    /// 経路を 1 回通す。止められた・失敗したときは false。
    private func playRouteOnce(_ route: LocationRoute, udid: String) async -> Bool {
        do {
            switch route.playback {
            case .simctl:
                try await simctl.startRoute(udid: udid, points: route.points, speed: route.speed, interval: route.updateInterval)
                // 通り終わるまで待つ（繰り返すときは、そのあと最初から始める）
                try? await Task.sleep(for: .seconds(route.estimatedDuration + 1))
            case .timed:
                for (index, point) in route.points.enumerated() {
                    if index > 0 {
                        try? await Task.sleep(for: .seconds(max(point.delay, 0)))
                    }
                    if Task.isCancelled {
                        return false
                    }
                    try await simctl.setLocation(udid: udid, to: .coordinate(latitude: point.latitude, longitude: point.longitude))
                }
            }
            return !Task.isCancelled
        } catch {
            errorMessage = error.localizedDescription
            playingRoute = nil
            return false
        }
    }

    /// 再生を止める。`simctl` に任せた再生は、`clearsLocation` が true なら位置の疑似も消して止める。
    func stopRoute(clearsLocation: Bool = true) {
        let wasSimctl = playingRoute?.playback == .simctl
        routeTask?.cancel()
        routeTask = nil
        playingRoute = nil
        if clearsLocation, wasSimctl, let device = selectedDevice, device.isBooted {
            let simctl = simctl
            Task { try? await simctl.setLocation(udid: device.udid, to: nil) }
        }
    }
}
