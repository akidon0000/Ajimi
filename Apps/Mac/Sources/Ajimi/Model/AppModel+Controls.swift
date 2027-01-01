import AppKit
import AXSimCore

/// 今の画面。最前面のアプリと、エージェント付きなら UIViewController の並び。
struct ScreenInfo: Equatable {
    var appName: String
    var bundleID: String?
    var viewControllers: [AgentDump.ViewControllerInfo]

    /// いちばん奥（見えている）の UIViewController。
    var visibleController: AgentDump.ViewControllerInfo? {
        viewControllers.last
    }
}

/// タッチのモードのキーボードの状態。
struct KeyboardState {
    /// シミュレーターに送って、まだ離していないキー（HID の usage code）。窓を離れたときにまとめて離す。
    var pressedKeys = Set<UInt64>()
    /// タップの直後に、画面が落ち着くのを待たずにツリーを取り直す処理。動いているあいだは、打ったキーを預かる。
    var touchRefreshTask: Task<Void, Never>?
    /// タップの直後の取り直しを待っているキーの処理。終わったら、元の間隔で順に流す。
    var waitingKeys = [HeldKey]()
    /// 預かったキーに、文字を打つキーがあるか。
    var hasWaitingText = false
    /// 預かったキーを流し直している途中か。途中に打ったキーも、後ろに並べる。
    var isReplaying = false

    struct HeldKey {
        /// 元のキーの時刻（`NSEvent.timestamp`）。流し直すときに間隔を守る。
        let time: TimeInterval
        let run: @MainActor () -> Void
    }
}

/// 端末のボタン、指の操作、文字サイズ、スクリーンショット、録画。
extension AppModel {
    /// 画面の大きさ（ポイント）。表示とタッチの座標はこれを基準にする。
    /// ツリーがまだ無い（または取れていない）ときは、画素から 3 倍として見込む。タッチは割合で送るので、
    /// 見込みがずれていても表示と同じ大きさを使えば、指を置く位置は合う。
    var screenSizePoints: CGSize {
        if let size = snapshot?.screenSize, size.width > 0, size.height > 0 {
            return size
        }
        if let display {
            return display.pointSize
        }
        let pixels = stream?.pixelSize ?? .zero
        return pixels.width > 0 ? CGSize(width: pixels.width / 3, height: pixels.height / 3) : CGSize(width: 402, height: 874)
    }

    func prepareTouch(session: SimulatorSession) {
        guard let input = try? TouchInput(session: session) else { return }
        touch = input
        // 最初のつなぎに 0.5 秒ほどかかるので、裏で済ませておく
        Task.detached { try? input.prepare() }
    }

    // MARK: - マウスをそのまま指として送る（タッチのモード）

    func touchDown(at point: CGPoint) {
        mirrorTouchDown(point)
        report { try touch?.touchDown(at: point, screenSize: screenSizePoints) }
    }

    func touchMove(to point: CGPoint) {
        mirrorTouchMove(point)
        report { try touch?.touchMove(to: point, screenSize: screenSizePoints) }
    }

    func touchUp(at point: CGPoint) {
        mirrorTouchUp(point)
        report { try touch?.touchUp(at: point, screenSize: screenSizePoints) }
        refreshSoonAfterTouch()
    }

    /// タップのあとは、画面が落ち着くのを待たずに早めにツリーを取り直す。
    /// 入力中は文字のカーソルが点滅して画面が変わり続けるので、待つと 3 秒ほど遅れ、欄をタップしてすぐ打った文字を欄へ送れなかった。
    func refreshSoonAfterTouch() {
        guard keyboard.touchRefreshTask == nil else { return }
        let touch = touch
        keyboard.touchRefreshTask = Task { [weak self] in
            // 起動の直後は dtuhidd の準備を待ってからタップが送られる。数え始めるのは、送り終えてから
            if let touch {
                await Task.detached { touch.waitUntilSent() }.value
            }
            try? await Task.sleep(for: .milliseconds(300))
            await self?.refreshWhenIdle()
            // キーボードが出るまでに少しかかることがあるので、まだ入力中でなければもう 1 回。
            // 預かったキーに文字があるなら、欄に打つつもりなので、入力中になるまで最長 2.5 秒待つ
            // （文字のキーは VoiceOver の操作に割り当てが無いので、待っても失うものが無い）
            let deadline = Date().addingTimeInterval(2.5)
            repeat {
                guard self?.isEditingText == false else { break }
                try? await Task.sleep(for: .milliseconds(400))
                await self?.refreshWhenIdle()
            } while self?.keyboard.hasWaitingText == true && Date() < deadline
            await self?.replayHeldKeys()
            self?.keyboard.touchRefreshTask = nil
        }
    }

    /// タップの直後の取り直しを待っているか。
    var isWaitingForTouchRefresh: Bool {
        keyboard.touchRefreshTask != nil
    }

    /// 押したキーを預かるか。タッチのモードで、タップの直後の取り直しが終わるまで（流し直しを含む）。
    /// 取り直しの途中で入力中と分かっても、預かったキーを流し終えるまでは預かる。先に送ると順番が入れ替わり、
    /// 預かっていた Delete があとから届いて、打った文字を消していた（「Welcome」が「Wecome」になった）。
    var shouldHoldKeys: Bool {
        isWaitingForTouchRefresh || hasHeldKeys
    }

    /// 預かっているキーがあるか（離す・修飾キーも、順番を守るために預ける）。
    var hasHeldKeys: Bool {
        !keyboard.waitingKeys.isEmpty || keyboard.isReplaying
    }

    func holdKey(at time: TimeInterval, isText: Bool, run: @escaping @MainActor () -> Void) {
        keyboard.waitingKeys.append(KeyboardState.HeldKey(time: time, run: run))
        if isText {
            keyboard.hasWaitingText = true
        }
    }

    /// 預かったキーを、打ったときの間隔（15 ミリ秒〜0.2 秒）を守って順に流す。
    /// 押す・離すを間を空けずに続けて送ると、iOS が取りこぼすことがあった（「Welcome」が「Wecome」になった）。
    private func replayHeldKeys() async {
        keyboard.isReplaying = true
        var previous: TimeInterval?
        while !keyboard.waitingKeys.isEmpty {
            let key = keyboard.waitingKeys.removeFirst()
            if let previous {
                // 押す・離すを同じ時刻に送ると、iOS がそのキーを落とすことがあった。最低 15 ミリ秒は空ける
                let gap = min(max(key.time - previous, 0.015), 0.2)
                try? await Task.sleep(for: .seconds(gap))
            }
            previous = key.time
            key.run()
        }
        keyboard.isReplaying = false
        keyboard.hasWaitingText = false
    }

    private func refreshWhenIdle() async {
        while isRefreshing {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await refresh()
    }

    func report(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - キーボード（タッチのモードで、iOS の欄が入力中のとき）

    /// iOS のテキスト欄がキーボードで入力中か。入力中だけ、Mac のキーをそのままシミュレーターに送る。
    var isEditingText: Bool {
        snapshot?.allNodes.contains { $0.traits.contains(.isEditing) } ?? false
    }

    /// 入力中の欄へキーを送るか。操作のモードはなく、入力中の欄があるときだけ送る。
    var forwardsKeyboard: Bool {
        isEditingText
    }

    func keyDown(usage: UInt64) {
        guard let touch, keyboard.pressedKeys.insert(usage).inserted else { return }
        inputMirror?(.keyDown(usage))
        report { try touch.sendKey(usageCode: usage, down: true) }
    }

    func keyUp(usage: UInt64) {
        guard let touch, keyboard.pressedKeys.remove(usage) != nil else { return }
        inputMirror?(.keyUp(usage))
        report { try touch.sendKey(usageCode: usage, down: false) }
    }

    /// Caps Lock のように、押すたびに入・切が変わるキーを 1 回押す。
    func tapKey(usage: UInt64) {
        guard let touch else { return }
        inputMirror?(.tapKey(usage))
        report {
            try touch.sendKey(usageCode: usage, down: true)
            try touch.sendKey(usageCode: usage, down: false)
        }
    }

    /// 押したままのキーをすべて離す。窓やビューからキーボードの受け手が離れたときに呼ぶ（修飾キーが押されたままになるのを防ぐ）。
    func releaseAllKeys() {
        for usage in keyboard.pressedKeys {
            keyUp(usage: usage)
        }
    }

    // MARK: - ボタンとジェスチャー

    func press(_ button: HardwareButton) {
        guard let touch else { return }
        inputMirror?(.press(button))
        Task {
            do {
                try await touch.press(button)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - 音量

    static let volumeSteps = 16

    /// 音量を、スライダーで選んだ段まで動かす。差の分だけ音量ボタンを押す。
    /// 端（0 か 16）を選んだときは、見込みがずれていても必ず端に着くよう、全段の分を押す。
    func setVolume(to level: Int) {
        guard let touch else { return }
        let target = min(max(level, 0), Self.volumeSteps)
        inputMirror?(.volume(target))
        let isEdge = target == 0 || target == Self.volumeSteps
        let delta = isEdge ? (target == 0 ? -Self.volumeSteps : Self.volumeSteps) : target - volumeLevel
        volumeLevel = target
        if isEdge {
            isVolumeKnown = true
        }
        guard delta != 0 else { return }
        let button: HardwareButton = delta > 0 ? .volumeUp : .volumeDown
        let previous = volumeTask
        volumeTask = Task {
            await previous?.value
            for _ in 0..<abs(delta) {
                do {
                    try await touch.press(button, hold: .milliseconds(40))
                    try await Task.sleep(for: .milliseconds(60))
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
        }
    }

    /// 音量ボタンを 1 回押し、見込みも 1 段動かす（メニューとキーボードから）。
    func stepVolume(by step: Int) {
        setVolume(to: volumeLevel + step)
    }

    func perform(_ gesture: VoiceOverGesture) {
        guard let touch else { return }
        let size = screenSizePoints
        Task {
            do {
                try await gesture.perform(with: touch, screenSize: size)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - 文字サイズ

    func loadContentSize() async {
        guard let device = selectedDevice, device.isBooted else { return }
        contentSize = try? await simctl.contentSize(udid: device.udid)
    }

    /// 文字サイズを 1 段ずつ大きく・小さくする。
    func stepContentSize(by step: Int) async {
        let all = ContentSizeCategory.allCases
        let current = all.firstIndex(of: contentSize ?? .large) ?? all.firstIndex(of: .large) ?? 0
        let next = all[min(max(current + step, 0), all.count - 1)]
        await applyContentSize(next)
    }

    // MARK: - 側面のボタン

    func sendButton(usagePage: UInt64, usage: UInt64, down: Bool) {
        report { try touch?.sendButton(usagePage: usagePage, usage: usage, down: down) }
    }

    // MARK: - スクリーンショットと録画

    func takeScreenshot() async {
        guard let device = selectedDevice else { return }
        let url = Self.captureURL(prefix: "Ajimi", device: device, extension: "png")
        do {
            try await simctl.screenshot(udid: device.udid, display: captureDisplay, to: url)
            notice = String(localized: "Saved screenshot to \(url.lastPathComponent) on the Desktop")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var isRecording: Bool {
        recording?.isRunning ?? false
    }

    func toggleRecording() async {
        if let recording {
            await recording.stop()
            self.recording = nil
            notice = String(localized: "Saved recording to \(recording.url.lastPathComponent) on the Desktop")
            NSWorkspace.shared.activateFileViewerSelecting([recording.url])
            return
        }
        guard let device = selectedDevice else { return }
        let url = Self.captureURL(prefix: "Ajimi", device: device, extension: "mp4")
        do {
            recording = try simctl.startRecording(udid: device.udid, display: captureDisplay, to: url)
            notice = String(localized: "Recording… press the button again to stop")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopRecordingIfNeeded() {
        guard let recording else { return }
        self.recording = nil
        Task { await recording.stop() }
    }

    static func captureURL(prefix: String, device: SimulatorDevice, extension ext: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "\(prefix) \(device.name) \(formatter.string(from: Date())).\(ext)"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        return desktop.appendingPathComponent(name)
    }

    // MARK: - 今の画面

    /// 画面が変わったら、最前面のアプリと UIViewController を読み直す（1 秒に 1 回まで）。
    func updateScreenInfo(for snapshot: AXSnapshot) {
        guard Date().timeIntervalSince(lastScreenInfoAt) > 1, let device = selectedDevice else { return }
        lastScreenInfoAt = Date()
        let appName = snapshot.root.label?.trimmingCharacters(in: .whitespaces) ?? ""
        Task {
            var info = ScreenInfo(appName: appName, bundleID: nil, viewControllers: [])
            if let pid = snapshot.applicationPID {
                info.bundleID = try? await simctl.runningApplications(udid: device.udid)[pid]
            }
            // 入れ直されると変わるので、アプリが同じでも読み直す
            let found = await Task.detached { [info] in info.bundleID.flatMap { AppBuildInfo.read(udid: device.udid, bundleID: $0) } }.value
            guard selectedDevice?.udid == device.udid else { return }
            if appInfo != found {
                appInfo = found
            }
            if let bundleID = info.bundleID, agentBundleIDs.contains(bundleID),
               let app = storage.apps.first(where: { $0.bundleID == bundleID }),
               let dump = try? await AgentDump.request(udid: device.udid, app: app, simctl: simctl, timeout: .seconds(1)) {
                info.viewControllers = dump.viewControllers
            }
            if screenInfo != info {
                screenInfo = info
            }
        }
    }
}
