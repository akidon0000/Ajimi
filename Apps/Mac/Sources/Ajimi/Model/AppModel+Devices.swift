import AppKit
import AXSimCore

/// 端末の一覧と選択、起動と終了、外での変化への追従、MCP からのリンク。
extension AppModel {
    /// 開いている窓の状態（MCP からのリンクをどの窓が受けるかを決めるのに使う）。
    nonisolated(unsafe) static var registry = NSHashTable<AppModel>.weakObjects()

    static var all: [AppModel] {
        registry.allObjects
    }

    // MARK: - 窓の始まりと終わり

    /// 窓が出たときに一度だけ呼ぶ。MCP からのリンクと、端末の状態の見張りを始める。
    func start() {
        guard linkObserver == nil else { return }
        Self.registry.add(self)
        observeAppLink()
        startDeviceMonitor()
        loadDevices()
        // 窓のタブを切り替えるなどで stop() のあとにまた出たときは、つなぎ直す
        if session == nil, let udid = selectedDevice?.udid {
            select(udid: udid)
        }
    }

    /// 窓を閉じたときに呼ぶ。画面の受信、タッチの接続、見張りを止める。
    func stop() {
        if let linkObserver {
            DistributedNotificationCenter.default().removeObserver(linkObserver)
        }
        linkObserver = nil
        monitorTask?.cancel()
        monitorTask = nil
        disconnect()
        Self.registry.remove(self)
    }

    // MARK: - 端末を選ぶ

    static let lastSelectedUDIDKey = "lastSelectedUDID"

    func loadDevices() {
        do {
            devices = try SimulatorService.shared.get().devices().filter(\.isIOS)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        // 窓の値が無いとき（復元で失われたときなど）は、前回選んだ端末に戻す。勝手に別の端末を触らないように
        let preferred = preferredUDID ?? (remembersSelection ? UserDefaults.standard.string(forKey: Self.lastSelectedUDIDKey) : nil)
        if selectedDevice == nil, let first = devices.first(where: { $0.udid == preferred }) ?? devices.first(where: \.isBooted) ?? devices.first {
            select(udid: first.udid)
        }
    }

    func select(udid: String) {
        guard selectedDevice?.udid != udid || session == nil else { return }
        disconnect()
        selectedDevice = devices.first { $0.udid == udid }
        if remembersSelection {
            UserDefaults.standard.set(udid, forKey: Self.lastSelectedUDIDKey)
        }
        storage = StorageState()
        connect()
    }

    func bootSelected() async {
        guard let device = selectedDevice else { return }
        isBooting = true
        defer { isBooting = false }
        do {
            try await simctl.boot(udid: device.udid)
            loadDevices()
            selectedDevice = devices.first { $0.udid == device.udid }
            disconnect()
            connect()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func shutdownSelected() async {
        guard let device = selectedDevice else { return }
        disconnect()
        do {
            try await simctl.shutdown(udid: device.udid)
        } catch {
            errorMessage = error.localizedDescription
        }
        loadDevices()
        selectedDevice = devices.first { $0.udid == device.udid }
    }

    /// 最前面のアプリが続けて取れないときに、シミュレーターの中のブリッジを起動し直し、
    /// アプリの側の問い合わせ口も作り直す（ax-simulator の ADR 0010）。
    func recoverAccessibilityBridge() async {
        guard let device = selectedDevice else { return }
        lastRecoveryAt = Date()
        do {
            try await simctl.restartAccessibilityBridge(udid: device.udid)
            session?.renewAccessibilityClient()
            try await Task.sleep(for: .seconds(2))
            // 起動し直したブリッジが落ち着くまで、さらに待ってから求める
            nextRefreshAllowedAt = Date().addingTimeInterval(5)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 利用者が選ぶ「つなぎ直す」。ツリーが取れないときに、待たずにすぐ回復を試す。
    func reconnectAccessibility() async {
        errorMessage = nil
        isTreeUnavailable = false
        await recoverAccessibilityBridge()
        nextRefreshAllowedAt = .distantPast
        await refresh()
    }

    // MARK: - 端末の状態を見張る

    /// 外で起動・終了された端末に追いつく。Simulator.app や simctl で操作されても、つなぎ直す。
    func startDeviceMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.checkDevices()
            }
        }
    }

    func checkDevices() {
        guard let service = try? SimulatorService.shared.get() else { return }
        let latest = service.devices().filter(\.isIOS)
        if latest != devices {
            devices = latest
        }
        guard let selected = selectedDevice, let current = latest.first(where: { $0.udid == selected.udid }) else {
            // 選んでいた端末が削除されたときは、ほかの画面に出していない端末へ移る
            let isDeleted = selectedDevice != nil
            let shown = Set(Self.all.compactMap(\.selectedDevice?.udid))
            let others = latest.filter { !shown.contains($0.udid) }
            if let next = others.first(where: \.isBooted) ?? (isDeleted ? others.first : nil) {
                select(udid: next.udid)
            } else if isDeleted {
                disconnect()
                selectedDevice = nil
            }
            return
        }
        if current != selected {
            selectedDevice = current
        }
        if current.isBooted, session == nil, !isBooting {
            connect()
        } else if !current.isBooted, session != nil {
            disconnect()
        }
    }

    // MARK: - アプリからのリンク（MCP の show_in_app）

    func observeAppLink() {
        linkObserver = DistributedNotificationCenter.default().addObserver(
            forName: AppLink.notificationName, object: nil, queue: .main
        ) { [weak self] notification in
            let udid = notification.userInfo?["udid"] as? String
            let elementID = notification.userInfo?["elementID"] as? String
            Task { @MainActor in
                guard let self, let udid else { return }
                // 窓が複数あるときは、その端末を開いている窓だけが応える。無ければ最初の窓が切り替える
                let showing = AppModel.all.contains { $0.selectedDevice?.udid == udid }
                guard self.selectedDevice?.udid == udid || (!showing && AppModel.all.first === self) else { return }
                NSApp.activate()
                if self.devices.isEmpty {
                    self.loadDevices()
                }
                self.select(udid: udid)
                await self.refresh()
                if let elementID, self.order?.index(of: elementID) != nil {
                    self.focusedID = elementID
                }
            }
        }
    }
}
