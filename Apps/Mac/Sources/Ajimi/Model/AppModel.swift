import AppKit
import AXSimCore
import Observation

/// 画面の状態。選んでいる端末、最新のツリー、VoiceOver のカーソル、監査の結果を持つ。
@MainActor
@Observable
final class AppModel: Identifiable {
    // MARK: 端末

    var devices = [SimulatorDevice]()
    /// 端末の一覧（「シミュレーターを管理」）で出す、端末ごとのユーザーのアプリ（UDID → アプリ）。
    var deviceApps = [String: [InstalledApp]]()
    var selectedDevice: SimulatorDevice? {
        didSet {
            if selectedDevice?.deviceTypeName != oldValue?.deviceTypeName {
                profile = selectedDevice.flatMap { DeviceProfile.load(deviceType: $0.deviceTypeName) }
            }
        }
    }

    /// 選んだ端末の機種の、画面と枠の形。
    private(set) var profile: DeviceProfile?
    private(set) var session: SimulatorSession?
    var stream: ScreenStream?
    /// 画面の更新を表示側へ伝える。毎フレーム SwiftUI を描き直さないよう、観測の外に置く。
    @ObservationIgnored let frameSignal = FrameSignal()
    var isBooting = false
    /// この窓で開きたい端末（新しいウィンドウで開いたとき）。
    var preferredUDID: String?
    /// 操作を並べたほかの画面へ送る口。同期を入れている窓の `PaneGroup` が設定する。
    @ObservationIgnored var inputMirror: ((MirroredInput) -> Void)?
    /// 設定を同期している間の、並べた全部の画面。同期していなければ nil。
    @ObservationIgnored var settingsPeers: (() -> [AppModel])?
    /// 選んだ端末を「前回の端末」として覚えるか。並べた 2 台目以降の画面は覚えない。
    @ObservationIgnored var remembersSelection = true

    // MARK: 操作（dtuhidd）

    /// 指の操作とボタン。シミュレーターにつないだときに作る。
    var touch: TouchInput?
    var recording: ScreenRecording?
    /// シミュレーターの文字サイズ。
    var contentSize: ContentSizeCategory?
    /// 今の画面（アプリと UIViewController）。
    var screenInfo: ScreenInfo?
    /// 最前面のアプリの版とビルド。ホーム画面や標準のアプリでは nil。
    var appInfo: AppBuildInfo?
    /// 撮った・録ったなどの短い知らせ。
    var notice: String?
    /// エージェント付きで起動したアプリ。画面の UIViewController を読める。
    @ObservationIgnored var agentBundleIDs = Set<String>()
    /// タッチのモードのキーボードの状態（AppModel+Controls.swift）。
    @ObservationIgnored var keyboard = KeyboardState()
    @ObservationIgnored var lastScreenInfoAt = Date.distantPast

    // MARK: ツリーとカーソル

    var snapshot: AXSnapshot?
    var order: VoiceOverOrder?
    var focusedID: String? {
        didSet {
            if focusedID != oldValue {
                focusDidChange()
            }
        }
    }

    var issues = [AuditIssue]()
    /// 文字を大きくして確かめた結果。画面が変わって要素が消えたものは出さない。
    var dynamicTypeIssues = [AuditIssue]()
    var isCheckingDynamicType = false
    /// シミュレーターの中の本物の VoiceOver が動いているか。
    var isSimulatorVoiceOverOn = false
    /// シミュレーターの「設定 > アクセシビリティ」の今の値（コントロールセンターに出す）。
    var accessibilityStates = [AccessibilitySetting: Bool]()
    var isDarkAppearance = false
    /// シミュレーターのカメラに流す映像。
    let camera = CameraFeed.shared
    /// 設定で与えた疑似の位置。シミュレーターからは読めないので、こちらで覚える（nil は与えていない）。
    var simulatedLocation: SimulatedLocation?
    let macLocation = MacLocation()
    /// 再生している経路（nil は再生していない）。
    var playingRoute: LocationRoute?
    @ObservationIgnored var routeTask: Task<Void, Never>?
    /// 音量の見込み（0〜16 段。iOS の音量ボタン 1 回で 1 段）。シミュレーターの音量は外から読めないので、
    /// 押した回数から数える。端まで動かしたときだけ本当の値と合う（isVolumeKnown）。
    var volumeLevel = 8
    var isVolumeKnown = false
    @ObservationIgnored var volumeTask: Task<Void, Never>?
    /// 本物の VoiceOver のカーソルが最後にいた要素。これが変わったときだけカーソルを合わせる（手で動かした位置を消さない）。
    @ObservationIgnored var lastRealVoiceOverFocusID: String?
    private(set) var isRefreshing = false
    var isAuditing = false
    var errorMessage: String?
    /// ツリーが続けて取れず、帯で知らせている。帯に「つなぎ直す」を出す。
    var isTreeUnavailable = false

    // MARK: 表示の設定

    var settings = OverlaySettings.load() {
        didSet { settings.save() }
    }

    let speech = SpeechOutput()
    let simctl = Simctl()
    var language = OutputLanguage.preferred

    // MARK: 保存データ

    var storage = StorageState()

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var dirtySince: Date?
    @ObservationIgnored private var lastFrameAt = Date.distantPast
    /// 折りたためる端末の、いま映していないほうの画面。
    @ObservationIgnored var standby: ScreenStream?
    @ObservationIgnored var displayCheck: Task<Void, Never>?
    /// 折りたためる端末の開き具合（0 = 閉じる、180 = 開ききる）。
    var hingeAngle = 0.0
    /// 端末に最後に送った角度。
    @ObservationIgnored var hingeSent = 0.0
    @ObservationIgnored var hingeMovedAt = Date.distantPast
    @ObservationIgnored var hingeSending: Task<Void, Never>?
    @ObservationIgnored var hingeSwing: Task<Void, Never>?
    /// 開閉の途中の姿に、両方の画面の更新を伝える。
    @ObservationIgnored let foldSignal = FrameSignal()
    @ObservationIgnored var linkObserver: NSObjectProtocol?
    @ObservationIgnored var monitorTask: Task<Void, Never>?
    /// ツリーの取得が続けて失敗した回数。アプリの起動中など一時的な失敗では知らせない。
    @ObservationIgnored private var consecutiveFailures = 0
    /// 起動しきるまでツリーを求めない。起動の途中に求めると、その起動の間ずっと取れなくなるため。
    @ObservationIgnored private var isBootSettled = false
    @ObservationIgnored var lastRecoveryAt = Date.distantPast
    /// この時刻まではツリーを求めない。失敗が続くとき、起動途中のブリッジに求め続けて壊さないため（ax-simulator の ADR 0010）。
    @ObservationIgnored var nextRefreshAllowedAt = Date.distantPast

    /// SwiftUI は窓のビューを作り直すたびに初期化子を呼ぶことがあるので、ここでは何も動かさない。見張りは start() で始める。
    init(preferredUDID: String? = nil) {
        self.preferredUDID = preferredUDID
    }

    func connect() {
        guard let device = selectedDevice, device.isBooted else { return }
        do {
            let session = try SimulatorSession(udid: device.udid, service: SimulatorService.shared.get())
            prepareTouch(session: session)
            self.session = session
            try attachScreens(session: session)
            errorMessage = nil
            consecutiveFailures = 0
            nextRefreshAllowedAt = .distantPast
            isBootSettled = false
            startRefreshLoop()
            Task { await settleBootThenRefresh(udid: device.udid) }
            Task { await armCamera(on: device) }
        } catch {
            // 起動の途中では画面がまだ無い。端末の見張りが 2 秒ごとにつなぎ直す
            session = nil
            touch = nil
        }
    }

    /// 起動しきるのを待ってから、最初のツリーを取る。
    /// `simctl bootstatus` は起動の途中でも返ることがあるので、起動から 20 秒たつまでは待つ。
    private func settleBootThenRefresh(udid: String) async {
        try? await simctl.waitUntilBooted(udid: udid)
        let bootedAt = (try? SimulatorService.shared.get().device(udid: udid))?.flatMap(\.lastBootedAt)
        if let bootedAt {
            let remaining = 20 - Date().timeIntervalSince(bootedAt)
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
            }
        }
        guard selectedDevice?.udid == udid, session != nil else { return }
        isBootSettled = true
        await refresh()
        await loadApps()
        await loadAccessibilityState()
        await loadContentSize()
    }

    func disconnect() {
        touch = nil
        stopRecordingIfNeeded()
        screenInfo = nil
        appInfo = nil
        isBootSettled = false
        errorMessage = nil
        isTreeUnavailable = false
        refreshTask?.cancel()
        refreshTask = nil
        displayCheck?.cancel()
        displayCheck = nil
        standby?.stop()
        standby = nil
        stream?.stop()
        stream = nil
        session = nil
        snapshot = nil
        order = nil
        issues = []
        focusedID = nil
    }

    // MARK: - 画面の更新を追ってツリーを取り直す

    func frameDidChange() {
        frameSignal.fire()
        lastFrameAt = Date()
        if !isDirty {
            isDirty = true
            dirtySince = Date()
        }
    }

    /// 画面の動きが落ち着いたら（または 2 秒たったら）ツリーを取り直す。
    private func startRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.isBootSettled, self.settings.autoRefresh, self.isDirty, !self.isRefreshing,
                      Date() >= self.nextRefreshAllowedAt else { continue }
                let settled = Date().timeIntervalSince(self.lastFrameAt) > 0.35
                let waitedLong = Date().timeIntervalSince(self.dirtySince ?? Date()) > 2
                if settled || waitedLong {
                    await self.refresh()
                }
            }
        }
    }

    func refresh() async {
        guard let session, isBootSettled, !isRefreshing, !isCheckingDynamicType else { return }
        isRefreshing = true
        isDirty = false
        dirtySince = nil
        defer { isRefreshing = false }
        do {
            let snapshot = try await Task.detached { try session.snapshot() }.value
            apply(snapshot)
            reselectScreenIfNeeded(for: snapshot.screenSize)
            updateScreenInfo(for: snapshot)
            if settings.autoAudit {
                await runAudit(deep: false)
            }
            errorMessage = nil
            isTreeUnavailable = false
            consecutiveFailures = 0
        } catch SimulatorError.noFrontmostApplication {
            consecutiveFailures += 1
            // 1, 2, 4, 8 秒と間を空ける。250ms おきに求め続けると、起動し直したブリッジが立ち上がれない疑いがある
            nextRefreshAllowedAt = Date().addingTimeInterval(min(pow(2, Double(consecutiveFailures - 1)), 8))
            isDirty = true
            dirtySince = dirtySince ?? Date()
            // アプリの切り替えの途中は取れないことがある。続くときはシミュレーターの中のブリッジを起動し直す
            if consecutiveFailures >= 3, Date().timeIntervalSince(lastRecoveryAt) > 30 {
                await recoverAccessibilityBridge()
            } else if consecutiveFailures >= 6 {
                errorMessage = SimulatorError.noFrontmostApplication.localizedDescription
                isTreeUnavailable = true
            }
        } catch {
            consecutiveFailures += 1
            if consecutiveFailures >= 3 {
                errorMessage = error.localizedDescription
            }
            isDirty = true
            dirtySince = dirtySince ?? Date()
        }
    }

    private func apply(_ snapshot: AXSnapshot) {
        self.snapshot = snapshot
        let order = VoiceOverOrder(snapshot: snapshot)
        self.order = order
        // 本物の VoiceOver のカーソルは、動いたときだけ追う
        if let real = order.stops.first(where: snapshot.isAssistiveFocused), real.id != lastRealVoiceOverFocusID {
            lastRealVoiceOverFocusID = real.id
            focusedID = real.id
            return
        }
        // 利用者が選んだ要素が画面から消えたら、フォーカスも外す。最初の要素には自動で当てない（ax-simulator の ADR 0025）
        if let focusedID, order.index(of: focusedID) == nil {
            self.focusedID = nil
        }
    }
}

/// 画面が更新されたことを、表示している NSView に直接伝える。
@MainActor
final class FrameSignal {
    var handler: (() -> Void)?

    func fire() {
        handler?()
    }
}

/// 表示の切り替え。UserDefaults に残す。
struct OverlaySettings: Codable, Equatable {
    var showFrames = true
    var showNumbers = true
    var showPath = false
    var showIssues = true
    var showNext = true
    var autoRefresh = true
    var autoAudit = true
    var speakAloud = false

    private static let key = "overlaySettings"

    static func load() -> OverlaySettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(OverlaySettings.self, from: data) else { return OverlaySettings() }
        return settings
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
