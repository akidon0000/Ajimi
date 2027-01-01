import AppKit
import AXSimCore
import Foundation

/// コントロールセンターの操作。外観、文字サイズ、アクセシビリティの設定。
extension AppModel {
    /// 起動しきったあとと、コントロールセンターを開き直したときに読む。
    func loadAccessibilityState() async {
        guard let device = selectedDevice, device.isBooted else { return }
        if let states = try? await simctl.accessibilitySettings(udid: device.udid) {
            accessibilityStates = states
            isSimulatorVoiceOverOn = states[.voiceOver] ?? false
        }
        isDarkAppearance = await (try? simctl.isDarkAppearance(udid: device.udid)) ?? false
    }

    func isOn(_ setting: AccessibilitySetting) -> Bool {
        accessibilityStates[setting] ?? false
    }

    /// 切り替える。押した瞬間に見た目を変え、シミュレーターから返った値で確かめる。
    func toggle(_ setting: AccessibilitySetting) async {
        if setting == .voiceOver {
            await setSimulatorVoiceOver(!isSimulatorVoiceOverOn)
            accessibilityStates[.voiceOver] = isSimulatorVoiceOverOn
            return
        }
        guard let device = selectedDevice else { return }
        let enabled = !isOn(setting)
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

    /// 位置情報を決める。nil で消す。
    func applyLocation(_ location: SimulatedLocation?) async {
        guard let device = selectedDevice, device.isBooted else { return }
        // 経路を再生していたら止める。`simctl` の再生は、新しい位置を入れる前に、いったん消してから
        let wasSimctlRoute = playingRoute?.playback == .simctl
        stopRoute(clearsLocation: false)
        if wasSimctlRoute {
            try? await simctl.setLocation(udid: device.udid, to: nil)
        }
        do {
            try await simctl.setLocation(udid: device.udid, to: location)
            simulatedLocation = location
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// この Mac の現在地を、シミュレーターの位置情報にする。
    func applyMacLocation() async {
        do {
            let coordinate = try await macLocation.current()
            await applyLocation(.coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// カメラの映像を切り替える。流すときは、シミュレーターの中のこれから起動するアプリ全部にカメラの dylib を差し込む
    /// （すでに動いているアプリは、起動し直すまで元のカメラのまま）。
    func applyCamera(_ source: CameraFeed.Source) async {
        guard let device = selectedDevice, device.isBooted else { return }
        let wasOn = camera.source.isOn
        if source.isOn {
            do {
                try await simctl.enableCameraInjection(udid: device.udid)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        await camera.use(source)
        if let message = camera.errorMessage {
            errorMessage = message
        }
        if !source.isOn || !camera.source.isOn {
            try? await simctl.disableCameraInjection(udid: device.udid)
        }
        camera.persist()
        // 映像のもとを入れたとき・切ったときは、動いているアプリを起動し直さないと反映されない
        if wasOn != camera.source.isOn {
            await restartFrontAppForCamera(on: device)
        }
    }

    /// 端末につないだとき、カメラの映像のもと（既定は Mac のカメラ）を待ち受けにして、これから起動するアプリに差し込む。
    /// 動いているアプリは起動し直さない（起動し直すのは、利用者が映像のもとを切り替えたとき）。
    func armCamera(on device: SimulatorDevice) async {
        await camera.restoreIfNeeded()
        if camera.source.isOn {
            try? await simctl.enableCameraInjection(udid: device.udid)
        }
    }

    /// 「カメラの切り替えのとき、アプリを自動で起動し直す」を了承したか。
    static let restartsAppOnCameraChangeKey = "restartsAppOnCameraChange"

    /// 動いているアプリ（Apple 以外）を起動し直して、カメラの差し替えを反映する。
    /// 画面の情報（ツリー）が取れないことがあり、前面のアプリを確実には決められないので、動いているものをまとめて起動し直す
    /// （前面だと分かっているアプリは最後にして、前面に残す）。
    /// 最初の 1 回は、アプリの状態が消えることをユーザーに知らせて確かめる。了承されたら、これからは確かめずに自動で行う。
    private func restartFrontAppForCamera(on device: SimulatorDevice) async {
        let running = await ((try? simctl.runningApplications(udid: device.udid)) ?? [:]).values
        var bundleIDs = Set(running.filter { !$0.hasPrefix("com.apple.") }).sorted()
        guard !bundleIDs.isEmpty else { return }
        if let front = screenInfo?.bundleID, let index = bundleIDs.firstIndex(of: front) {
            bundleIDs.append(bundleIDs.remove(at: index))
        }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.restartsAppOnCameraChangeKey) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Restarting apps to simulate the camera")
            alert.informativeText = String(localized: "The camera image reaches an app because a camera library is added to it when it starts.")
            alert.addButton(withTitle: String(localized: "Restart"))
            alert.addButton(withTitle: String(localized: "Not Now"))
            // 「次回から表示しない」を入れて「再起動」を選ぶと、これからは確認せずに自動で再起動する
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Don’t show this again")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on {
                defaults.set(true, forKey: Self.restartsAppOnCameraChangeKey)
            }
        }
        for bundleID in bundleIDs {
            do {
                try await simctl.launch(udid: device.udid, bundleID: bundleID, terminateRunning: true)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func toggleAppearance() async {
        let dark = !isDarkAppearance
        isDarkAppearance = dark
        await setAppearance(dark: dark)
        await refreshAfterLayoutChange()
    }

    /// 文字サイズのスライダーから。
    func applyContentSize(_ size: ContentSizeCategory) async {
        guard size != contentSize else { return }
        await setContentSize(size)
        await refreshAfterLayoutChange()
    }

    /// 文字の太さや大きさが変わると配置が変わるので、少し待ってからツリーを読み直す。
    func refreshAfterLayoutChange() async {
        try? await Task.sleep(for: .milliseconds(700))
        await refresh()
    }
}
