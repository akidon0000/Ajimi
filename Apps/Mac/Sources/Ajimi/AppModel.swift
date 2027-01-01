import AppKit
import AjimiKit
import Observation

/// 小皿に出す、開いている途中の様子
struct Launch: Equatable {
    var title: String
    var detail: String
    /// 皿の満ち具合（0〜1）
    var fraction: Double
    /// そこまで満たすのにかける秒数
    var pace = 0.6
    var isFinished = false
}

@MainActor @Observable
final class AppModel {
    /// 端末の画面の代わりに、窓の中央に出すもの
    enum Notice: Equatable {
        /// 初めてのサーバーなので、開いてよいか聞いている
        case confirming(OpenRequest)
        case failed(OpenRequest?, String)
    }

    struct Running: Equatable {
        let request: OpenRequest
        var device: Device
    }

    private(set) var notice: Notice?
    private(set) var launch: Launch? { didSet { if launch != oldValue { onLaunchChange?() } } }
    /// 開いている PR と端末。起動の途中から入る
    private(set) var running: Running?
    /// 窓の中に出している端末の画面。出せなかったときは nil で、Xcode の画面を開いている
    private(set) var screen: DeviceScreen?
    private(set) var devices: [Device] = []
    private(set) var devicesError: String?
    private(set) var trustedServers: [String]
    private(set) var recents: [RecentPullRequest]
    /// 選んだ端末。nil なら自動で選ぶ
    var preferredDevice: String? { didSet { defaults.set(preferredDevice, forKey: "preferredDevice") } }

    /// 窓を出す
    @ObservationIgnored var onPresent: (() -> Void)?
    @ObservationIgnored var onLaunchChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let launcher = Launcher()
    /// 受け取ったアプリ。別の端末で開き直すときに使う
    @ObservationIgnored private var app: FetchedApp?
    /// 動いている間に届いたリンク。終わってから、最後のものだけを開く
    @ObservationIgnored private var next: OpenRequest?
    private(set) var isLaunching = false

    init() {
        trustedServers = defaults.stringArray(forKey: "trustedServers") ?? []
        preferredDevice = defaults.string(forKey: "preferredDevice")
        recents = defaults.data(forKey: "recents").flatMap { try? JSONDecoder().decode([RecentPullRequest].self, from: $0) } ?? []
    }

    func loadDevices() async {
        do {
            devices = try await Simulator().devices()
            devicesError = nil
        } catch { devicesError = error.localizedDescription }
    }

    // MARK: - リンク

    func receive(_ url: URL) {
        do {
            let request = try OpenRequest(url: url)
            if isLaunching { next = request } else { consider(request) }
        } catch {
            if !isLaunching { fail(nil, error) }
        }
    }

    func trust(_ request: OpenRequest) {
        trustedServers.append(request.server.absoluteString)
        defaults.set(trustedServers, forKey: "trustedServers")
        notice = nil
        open(request)
    }

    func forget(_ server: String) {
        trustedServers.removeAll { $0 == server }
        defaults.set(trustedServers, forKey: "trustedServers")
    }

    func dismissNotice() { notice = nil }

    func closeScreen() {
        guard !isLaunching else { return }
        screen?.stop()
        screen = nil
        running = nil
        app = nil
    }

    /// PR のページを開く。ページが新しい鍵を作り、ここへ戻ってくる
    func openPage(server: URL, pullRequest: Int) { NSWorkspace.shared.open(server.appending(path: "pr/\(pullRequest)/mac")) }

    func reopen() {
        if let request = running?.request { openPage(server: request.server, pullRequest: request.pullRequest) }
    }

    /// Xcode の画面（Device Hub か Simulator.app）で開く
    func openInXcode() {
        guard let device = running?.device else { return }
        Task { do { try await Simulator().show(device) } catch { screen?.message = error.localizedDescription } }
    }

    /// 開く端末を選ぶ。アプリを開いていれば、受け取り済みのものをその端末で開き直す
    func select(_ device: Device) {
        guard !isLaunching else { return }
        preferredDevice = device.id
        guard let running, app != nil, running.device.id != device.id else { return }
        perform(running.request) { [self] in try await run(running.request, on: device) }
    }

    // MARK: - 開く

    private func consider(_ request: OpenRequest) {
        if trustedServers.contains(request.server.absoluteString) {
            notice = nil
            open(request)
        } else {
            notice = .confirming(request)
            onPresent?()
        }
    }

    private func open(_ request: OpenRequest) {
        perform(request) { [self] in
            launch = Launch(title: request.displayTitle, detail: "ビルドを取得中", fraction: 0.03)
            let app = try await launcher.fetch(request) { fraction in
                Task { @MainActor in self.downloaded(fraction) }
            }
            self.app = app
            remember(request)
            let found = try await Simulator().devices()
            devices = found
            try await run(request, on: Simulator.choose(from: found, preferred: preferredDevice, minimumOS: app.bundle.minimumOS))
        }
    }

    private func perform(_ request: OpenRequest, _ work: @escaping () async throws -> Void) {
        screen?.stop()
        screen = nil
        running = nil
        notice = nil
        isLaunching = true
        Task {
            do { try await work() } catch {
                screen?.stop()
                screen = nil
                running = nil
                fail(request, error)
            }
            isLaunching = false
            await loadDevices()
            if let request = next {
                next = nil
                consider(request)
            }
        }
    }

    private func run(_ request: OpenRequest, on device: Device) async throws {
        guard let app else { return }
        running = Running(request: request, device: device)
        try await launcher.run(app, on: device, present: { try await self.present(device) }, onBooted: { await self.screen?.enableTouch() }, onStep: { await self.entered($0, request, device) })
        launch = Launch(title: request.displayTitle, detail: "", fraction: 1, isFinished: true)
        // 満ちて笑ったところを見せてから、端末に替える
        try await Task.sleep(for: .milliseconds(900))
        launch = nil
        if screen != nil { onPresent?() }
    }

    private func entered(_ step: Step, _ request: OpenRequest, _ device: Device) {
        // 起動は長く、進み具合も分からない。止まって見えないように、ゆっくり満たす
        let (detail, fraction, pace): (String, Double, Double) = switch step {
        case .download: ("ビルドを取得中", 0.03, 0.6)
        case .boot: device.isBooted ? ("\(device.name) を準備中", 0.5, 0.6) : ("\(device.name) を起動中", 0.75, 20)
        case .install: ("インストール中", 0.85, 0.6)
        case .launch: ("アプリを開いています", 0.95, 0.6)
        }
        launch = Launch(title: request.displayTitle, detail: detail, fraction: fraction, pace: pace)
    }

    /// 受け取りは、全体の 4 割とみなす
    private func downloaded(_ fraction: Double) {
        guard isLaunching, running == nil, let current = launch else { return }
        launch?.fraction = max(current.fraction, 0.03 + 0.37 * fraction)
    }

    /// 窓の中に出す画面を用意する。Xcode が変わって出せないときは、Xcode の画面を開く
    private func present(_ device: Device) async throws {
        do {
            screen = try await DeviceScreen(device)
        } catch {
            NSLog("画面を窓の中に出せない: %@", error.localizedDescription)
            try await Simulator().show(device)
        }
    }

    private func fail(_ request: OpenRequest?, _ error: any Error) {
        launch = nil
        notice = .failed(request, error.localizedDescription)
        onPresent?()
    }

    private func remember(_ request: OpenRequest) {
        recents = recents.adding(RecentPullRequest(request))
        defaults.set(try? JSONEncoder().encode(recents), forKey: "recents")
    }
}

extension OpenRequest {
    var displayTitle: String { title.isEmpty ? "PR #\(pullRequest)" : title }
}
