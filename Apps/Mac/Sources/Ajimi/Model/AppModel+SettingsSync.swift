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

    /// 「設定を同期」を入れたときに、`source`（選んでいる画面）の今の設定へ揃える。違うものだけを変える。
    /// 途中で `source` の設定が変わっても古い値で上書きしないよう、値は入れる直前に読む。同期を切ったら、残りは入れない。
    func adoptSettings(of source: AppModel) async {
        guard session != nil, let device = selectedDevice, device.isBooted else { return }
        settings = source.settings
        if source.volumeLevel != volumeLevel {
            setVolume(to: source.volumeLevel)
        }
        await adoptLocation(of: source)
        await applyCameraInjection()
        // 端末の「設定」アプリなどで変えられていることがあるので、自分の今の値も読み直してから比べる
        await loadAccessibilityState()
        await loadContentSize()

        var isChanged = false
        if !Task.isCancelled, source.isDarkAppearance != isDarkAppearance {
            isDarkAppearance = source.isDarkAppearance
            await setAppearance(dark: isDarkAppearance)
            isChanged = true
        }
        if !Task.isCancelled, let size = source.contentSize, size != contentSize {
            await setContentSize(size)
            isChanged = true
        }
        for setting in AccessibilitySetting.allCases {
            guard !Task.isCancelled else { break }
            guard let enabled = source.accessibilityStates[setting], enabled != accessibilityStates[setting] else { continue }
            await setAccessibility(setting, enabled: enabled)
            isChanged = true
        }
        if isChanged {
            await refreshAfterLayoutChange()
        }
    }

    /// 経路を再生していれば、同じ経路を最初から再生する。
    private func adoptLocation(of source: AppModel) async {
        if let route = source.playingRoute {
            if playingRoute != route {
                playRoute(route)
            }
        } else if playingRoute != nil || source.simulatedLocation != simulatedLocation {
            await applyLocation(source.simulatedLocation)
        }
    }

    func applyAppearance(dark: Bool) async {
        isDarkAppearance = dark
        await setAppearance(dark: dark)
        await refreshAfterLayoutChange()
    }

    /// 決まった値にする（`toggle` は今の値を反転するので、画面ごとに状態が違うと揃わない）。
    func applyAccessibility(_ setting: AccessibilitySetting, enabled: Bool) async {
        await setAccessibility(setting, enabled: enabled)
        if setting != .voiceOver {
            await refreshAfterLayoutChange()
        }
    }

    private func setAccessibility(_ setting: AccessibilitySetting, enabled: Bool) async {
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
