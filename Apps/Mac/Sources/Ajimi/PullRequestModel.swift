import AppKit
import AjimiKit
import AXSimCore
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
final class PullRequestModel {
    /// 端末の画面の代わりに、窓の中央に出すもの
    enum Notice: Equatable {
        /// 初めてのサーバーか、ほかの人のフォークなので、開いてよいか聞いている
        case confirming(BuildSource)
        case failed(BuildSource?, String)
    }

    private(set) var notice: Notice?
    /// 窓に端末が無いときの、受け取りの様子
    private var preparing: Launch? { didSet { if preparing != oldValue { onLaunchChange?() } } }
    /// 端末ごとの、開いている途中の様子
    private(set) var progress: [String: Launch] = [:] { didSet { if progress != oldValue { onLaunchChange?() } } }
    /// 端末ごとの、開けなかった理由
    private(set) var failures: [String: String] = [:]
    /// 画面の上の小皿に出すもの。端末が複数あるときは、いちばん遅れているもの
    var launch: Launch? { preparing ?? progress.values.min { $0.fraction < $1.fraction } }
    /// 開いている PR。起動の途中から入る
    private(set) var running: BuildSource?
    private(set) var trustedServers: [String]
    /// 窓を出す
    @ObservationIgnored var onPresent: (() -> Void)?
    /// 窓に、その端末の画面を出す
    @ObservationIgnored var onShowDevice: ((String) -> Void)?
    @ObservationIgnored var onLaunchChange: (() -> Void)?
    /// 窓に開いている（チェックを入れた）端末の UDID
    @ObservationIgnored var openDevices: () -> [String] = { [] }
    /// いまのアプリを入れようとした端末。失敗した端末に、何度も入れ直さないためにも使う
    @ObservationIgnored private var handled: Set<String> = []

    let setup = SetupModel()
    let account: GitHubAccount
    let repositories: RepositoryList
    private let defaults: UserDefaults
    private let launcher: Launcher
    private let simulator: Simulator
    private let installedApp: @Sendable (_ udid: String, _ bundleID: String) -> AppBuildInfo?
    /// 端末に入れたアプリが、どの PR のものか
    let builds: InstalledBuilds
    /// 受け取ったアプリ。あとからチェックした端末にも入れる
    @ObservationIgnored private var app: FetchedApp?
    /// 動いている間に届いたリンク。終わってから、最後のものだけを開く
    @ObservationIgnored private var next: BuildSource?
    private(set) var isLaunching = false

    /// 引数は、テストで差し替えるためのもの
    init(account: GitHubAccount = GitHubAccount(), launcher: Launcher = Launcher(), simulator: Simulator = Simulator(), defaults: UserDefaults = .standard,
         installedApp: @escaping @Sendable (String, String) -> AppBuildInfo? = { AppBuildInfo.read(udid: $0, bundleID: $1) }) {
        self.account = account
        self.launcher = launcher
        self.simulator = simulator
        self.defaults = defaults
        self.installedApp = installedApp
        builds = InstalledBuilds(defaults: defaults)
        repositories = RepositoryList(account: account)
        trustedServers = defaults.stringArray(forKey: "trustedServers") ?? []
    }

    // MARK: - リンク

    func receive(_ url: URL) {
        do {
            let request = BuildSource.server(try OpenRequest(url: url))
            if isLaunching { next = request } else { consider(request) }
        } catch {
            if !isLaunching { fail(nil, error) }
        }
    }

    func trust(_ request: BuildSource) {
        if case let .server(link) = request {
            trustedServers.append(link.server.absoluteString)
            defaults.set(trustedServers, forKey: "trustedServers")
        }
        notice = nil
        open(request)
    }

    func forget(_ server: String) {
        trustedServers.removeAll { $0 == server }
        defaults.set(trustedServers, forKey: "trustedServers")
    }

    func dismissNotice() { notice = nil }
    func dismissFailure(on udid: String) { failures[udid] = nil }

    func close() {
        guard !isLaunching else { return }
        running = nil
        app = nil
        handled = []
        failures = [:]
    }

    /// 最新のビルドを受け取り直す
    func reopen(_ source: BuildSource) {
        switch source {
        case let .server(link):
            // ページが新しい鍵を作り、ここへ戻ってくる
            NSWorkspace.shared.open(link.server.appending(path: "pr/\(link.pullRequest)/mac"))
        case let .github(pullRequest):
            Task {
                await repositories.refresh()
                select(repositories.pullRequests[pullRequest.repository.id]?.first { $0.id == pullRequest.id } ?? pullRequest)
            }
        }
    }

    func reopen() {
        if let running { reopen(running) }
    }

    /// 一覧から選んだ PR を開く
    func select(_ pullRequest: GitHubPullRequest) {
        if isLaunching { next = .github(pullRequest) } else { consider(.github(pullRequest)) }
    }

    func isRunning(_ pullRequest: GitHubPullRequest) -> Bool {
        if case let .github(current) = running { current.id == pullRequest.id } else { false }
    }

    /// チェックが増えたら、その端末にも同じアプリを入れる
    func sync() {
        guard !isLaunching, let request = running, app != nil else { return }
        let added = openDevices().filter { !handled.contains($0) }
        guard !added.isEmpty else { return }
        handled.formUnion(added)
        perform(request) { [self] in
            running = request
            let found = try await simulator.devices()
            try await run(request, on: found.filter { added.contains($0.id) })
        }
    }

    // MARK: - 開く

    private func consider(_ request: BuildSource) {
        let isTrusted = switch request {
        case let .server(link): trustedServers.contains(link.server.absoluteString)
        // リポジトリは利用者が自分で登録したもの。フォークは、書き込めない人でも PR を出せるので、毎回聞く
        case let .github(pullRequest): !pullRequest.isFork
        }
        if isTrusted {
            notice = nil
            open(request)
        } else {
            notice = .confirming(request)
            onPresent?()
        }
    }

    private func open(_ request: BuildSource) {
        perform(request) { [self] in
            failures = [:]
            let waiting = Launch(title: request.displayTitle, detail: "ビルドを取得中", fraction: 0.03)
            let opened = openDevices()
            if opened.isEmpty { preparing = waiting }
            progress = Dictionary(uniqueKeysWithValues: opened.map { ($0, waiting) })
            let app = try await launcher.fetch(request, token: token(for: request)) { fraction in
                Task { @MainActor in self.downloaded(fraction) }
            }
            self.app = app
            handled = []
            let found = try await simulator.devices()
            let last = defaults.string(forKey: AppModel.lastSelectedUDIDKey)
            try await run(request, on: Simulator.targets(from: found, open: openDevices(), preferred: last, minimumOS: app.bundle.minimumOS))
        }
    }

    private func token(for source: BuildSource) async -> String? {
        if case .github = source { await account.token() } else { nil }
    }

    private func perform(_ request: BuildSource, _ work: @escaping () async throws -> Void) {
        notice = nil
        isLaunching = true
        Task {
            do { try await work() } catch {
                fail(request, error)
            }
            isLaunching = false
            if let request = next {
                next = nil
                consider(request)
            } else {
                // 開いている途中にチェックされた端末
                sync()
            }
        }
    }

    /// 端末ごとに並行して入れる。1 台で失敗しても、残りは続ける
    private func run(_ request: BuildSource, on devices: [Device]) async throws {
        preparing = nil
        progress = progress.filter { id, _ in devices.contains { $0.id == id } }
        guard let app, !devices.isEmpty else { return }
        running = request
        let tasks = devices.map { device in
            handled.insert(device.id)
            return Task { await self.run(app, request, on: device) }
        }
        var errors: [(Device, String)] = []
        for task in tasks {
            if let failure = await task.value { errors.append(failure) }
        }
        guard errors.count < devices.count else {
            throw AjimiError(errors.map { devices.count == 1 ? $0.1 : "\($0.0.name): \($0.1)" }.joined(separator: "\n"))
        }
        for (device, message) in errors { failures[device.id] = message }
        onPresent?()
    }

    /// 失敗したら、端末と理由を返す
    private func run(_ app: FetchedApp, _ request: BuildSource, on device: Device) async -> (Device, String)? {
        do {
            try await launcher.run(app, on: device, present: { try await self.present(device) }, onBooted: {}, onStep: { await self.entered($0, request, device) })
            if let installed = installedApp(device.id, app.bundle.identifier) {
                builds.record(BuildOrigin(request, bundlePath: installed.bundlePath), bundleID: installed.bundleID, on: device.id)
            }
            progress[device.id] = Launch(title: request.displayTitle, detail: "", fraction: 1, isFinished: true)
            // 満ちて笑ったところを見せてから、端末に替える
            try await Task.sleep(for: .milliseconds(900))
            progress[device.id] = nil
            return nil
        } catch {
            progress[device.id] = nil
            return (device, error.localizedDescription)
        }
    }

    private func entered(_ step: Step, _ request: BuildSource, _ device: Device) {
        // 起動は長く、進み具合も分からない。止まって見えないように、ゆっくり満たす
        let (detail, fraction, pace): (String, Double, Double) = switch step {
        case .download: ("ビルドを取得中", 0.03, 0.6)
        case .boot: device.isBooted ? ("\(device.name) を準備中", 0.5, 0.6) : ("\(device.name) を起動中", 0.75, 20)
        case .install: ("インストール中", 0.85, 0.6)
        case .launch: ("アプリを開いています", 0.95, 0.6)
        }
        preparing = nil
        progress[device.id] = Launch(title: request.displayTitle, detail: detail, fraction: fraction, pace: pace)
    }

    /// 受け取りは、全体の 4 割とみなす
    private func downloaded(_ fraction: Double) {
        let value = 0.03 + 0.37 * fraction
        preparing?.fraction = max(preparing?.fraction ?? 0, value)
        progress = progress.mapValues { launch in
            var launch = launch
            if launch.detail == "ビルドを取得中" { launch.fraction = max(launch.fraction, value) }
            return launch
        }
    }

    /// 端末を開いている窓が無いときだけ、その端末の窓を出す
    private func present(_ device: Device) async throws {
        if openDevices().isEmpty { onShowDevice?(device.id) }
    }

    private func fail(_ request: BuildSource?, _ error: any Error) {
        preparing = nil
        progress = [:]
        notice = .failed(request, error.localizedDescription)
        onPresent?()
    }
}
