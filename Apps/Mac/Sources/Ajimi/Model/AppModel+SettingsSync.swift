import AXSimCore
import CoreLocation
import Foundation

/// 「設定を同期」。設定（ダークモード、文字サイズ、アクセシビリティ、位置情報、カメラ、音量、表示のスイッチ）の変更を、
/// 並べたほかの画面にも同じ値で入れる。値は「切り替え」ではなく、決まった値で送る（画面ごとに今の状態が違っても揃う）。
extension AppModel {
    /// 設定を同期している間の、ほかの画面（つながっているものだけ）。
    var settingsSyncPeers: [AppModel] {
        (settingsPeers?() ?? []).filter { $0 !== self && $0.session != nil }
    }

    /// 自分と、設定を同期しているほかの画面に、同じ操作をする。
    func syncSettings(_ action: @escaping @MainActor (AppModel) async -> Void) async {
        await action(self)
        for peer in settingsSyncPeers {
            await action(peer)
        }
    }

    func applyAppearance(dark: Bool) async {
        isDarkAppearance = dark
        await setAppearance(dark: dark)
        await refreshAfterLayoutChange()
    }

    /// 決まった値にする（`toggle` は今の値を反転するので、画面ごとに状態が違うと揃わない）。
    func applyAccessibility(_ setting: AccessibilitySetting, enabled: Bool) async {
        if setting == .voiceOver {
            await setSimulatorVoiceOver(enabled)
            accessibilityStates[.voiceOver] = isSimulatorVoiceOverOn
            return
        }
        guard let device = selectedDevice else { return }
        accessibilityStates[setting] = enabled
        if enabled, let other = setting.exclusive {
            accessibilityStates[other] = false
        }
        do {
            accessibilityStates[setting] = try await simctl.setAccessibility(setting, enabled: enabled, udid: device.udid)
        } catch {
            accessibilityStates[setting] = !enabled
            errorMessage = error.localizedDescription
        }
        await refreshAfterLayoutChange()
    }

    /// この Mac の現在地を読む（読めなければ nil）。
    func macCoordinate() async -> CLLocationCoordinate2D? {
        do {
            return try await macLocation.current()
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// カメラの映像のもとは 1 つ。切り替えたとき、ほかの画面の端末にも、差し込みを入れる・外す（起動し直しはしない）。
    func applyCameraEverywhere(_ source: CameraFeed.Source) async {
        await applyCamera(source)
        for peer in settingsSyncPeers {
            await peer.applyCameraInjection()
        }
    }

    func applyCameraInjection() async {
        guard let device = selectedDevice, device.isBooted else { return }
        if camera.source.isOn {
            try? await simctl.enableCameraInjection(udid: device.udid)
        } else {
            try? await simctl.disableCameraInjection(udid: device.udid)
        }
    }

    /// 表示のスイッチ（枠、番号など）の値を、ほかの画面にも入れる。
    func syncOverlay(_ keyPath: WritableKeyPath<OverlaySettings, Bool>) {
        let value = settings[keyPath: keyPath]
        for peer in settingsSyncPeers {
            peer.settings[keyPath: keyPath] = value
        }
    }

    /// 音量を、ほかの画面にも同じ段へ。
    func syncVolume(to level: Int) {
        for peer in settingsSyncPeers {
            peer.setVolume(to: level)
        }
    }
}
