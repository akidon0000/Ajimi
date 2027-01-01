@testable import AjimiKit
@testable import AXSimCore
import Foundation
import Testing
@testable import Ajimi

/// PR を選んでから、端末で開くまで。通信と simctl だけを偽物にし、受け取り、解凍、端末の選び方は本物を通す
@MainActor
@Suite struct PullRequestModelTests {
    /// テストごとに別の名前のサーバーにする
    private let host = "\(UUID().uuidString.lowercased()).example.com"
    private let defaults: UserDefaults

    init() {
        let name = "ajimi-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
    }

    private func makeModel(_ simctl: FakeSimctl, installed: AppBuildInfo? = nil, open: @escaping () -> [String] = { [] }) -> PullRequestModel {
        let model = PullRequestModel(
            account: GitHubAccount(token: "test"),
            launcher: Launcher(command: simctl, downloader: Downloader(configuration: StubProtocol.configuration)),
            simulator: Simulator(command: simctl), defaults: defaults, installedApp: { _, _ in installed }
        )
        model.openDevices = open
        return model
    }

    /// PR の番号を鍵に入れておき、どの PR を受け取りに来たかを分かるようにする
    private func link(pr: Int = 1) -> URL {
        URL(string: "ajimi://open?server=https://\(host)&token=\(String(repeating: "k", count: 30))-\(pr)&pr=\(pr)&title=PR\(pr)")!
    }

    private func trustServer() { defaults.set(["https://\(host)"], forKey: "trustedServers") }

    @Test func 初めてのサーバーは_許可するまで何も受け取らない() async throws {
        let (archive, downloads, simctl) = (try await appArchive(), Recorder(), FakeSimctl(devices: ["A"]))
        StubProtocol.on(host) { _ in downloads.add("受け取り"); return (200, archive) }
        let model = makeModel(simctl)
        model.receive(link())
        guard case let .confirming(request) = model.notice else { Issue.record("聞いていない: \(String(describing: model.notice))"); return }
        try await Task.sleep(for: .milliseconds(100))
        #expect(downloads.all.isEmpty)

        model.trust(request)
        try await until("許可したら開く") { simctl.targets(of: "launch") == ["A"] && !model.isLaunching }
        #expect(makeModel(simctl).trustedServers == ["https://\(host)"], "次に起動したときは聞かない")
    }

    @Test func フォークのPRは_開く前に毎回聞く() throws {
        let pulls = #"[{"number":7,"title":"題","head":{"ref":"a","sha":"s","repo":{"id":2}},"base":{"repo":{"id":1}}},{"number":8,"title":"題","head":{"ref":"a","sha":"s","repo":{"id":1}},"base":{"repo":{"id":1}}}]"#
        let found = try GitHub.combine(pulls: Data(pulls.utf8), artifacts: Data(#"{"artifacts":[]}"#.utf8), in: #require(Repository("me/app")))
        let model = makeModel(FakeSimctl(devices: ["A"]))
        for _ in 1 ... 2 {
            model.select(found[0])
            #expect(model.notice == .confirming(.github(found[0])))
            model.dismissNotice()
        }
        model.select(found[1])
        #expect(model.notice == nil, "自分のリポジトリのブランチなら聞かない")
    }

    @Test func チェックした端末すべてに入れ_1台で失敗しても残りは開く() async throws {
        trustServer()
        let (archive, simctl) = (try await appArchive(), FakeSimctl(devices: ["A", "B", "C"], failing: ["B"]))
        StubProtocol.on(host) { _ in (200, archive) }
        let model = makeModel(simctl) { ["A", "B"] }
        model.receive(link())
        try await until("終わる") { model.running != nil && !model.isLaunching }
        #expect(simctl.targets(of: "launch") == ["A"])
        #expect(model.failures == ["B": "空きが足りない"])
        #expect(model.notice == nil, "開けた端末があるので、全体の失敗にはしない")
        #expect(Set(simctl.targets(of: "install")) == ["A", "B"], "チェックしていない C には入れない")
    }

    @Test func 入れたアプリのブランチを端末ごとに覚え_ほかで入れ直されたら出さない() async throws {
        trustServer()
        let (archive, simctl) = (try await appArchive(), FakeSimctl(devices: ["A", "B"]))
        StubProtocol.on(host) { _ in (200, archive) }
        var app = AppBuildInfo(bundleID: "com.example.sample", name: "Sample", bundlePath: "/Bundle/1/Sample.app")
        let model = makeModel(simctl, installed: app) { ["A"] }
        model.receive(URL(string: link().absoluteString + "&branch=orange-header&commit=b81e07d")!)
        try await until("終わる") { model.running != nil && !model.isLaunching }

        // 次に起動したときも分かる
        let builds = makeModel(simctl).builds
        let origin = try #require(builds.origin(of: app, on: "A"))
        #expect((origin.pullRequest, origin.branch, origin.commit) == (1, "orange-header", "b81e07d"))
        #expect(builds.origin(of: app, on: "B") == nil, "入れていない端末")
        app.bundlePath = "/Bundle/2/Sample.app"
        #expect(builds.origin(of: app, on: "A") == nil, "Xcode で入れ直したものを、PR のものと見せない")
    }

    @Test func どの端末でも開けなければ_端末ごとの理由を出す() async throws {
        trustServer()
        let (archive, simctl) = (try await appArchive(), FakeSimctl(devices: ["A", "B"], failing: ["A", "B"]))
        StubProtocol.on(host) { _ in (200, archive) }
        let model = makeModel(simctl) { ["A", "B"] }
        model.receive(link())
        try await until("終わる") { model.notice != nil && !model.isLaunching }
        guard case let .failed(_, message) = model.notice else { Issue.record("失敗を出していない"); return }
        #expect(message == "端末A: 空きが足りない\n端末B: 空きが足りない")
    }

    @Test func あとからチェックした端末にも入れ_同じ端末には入れ直さない() async throws {
        trustServer()
        let (archive, downloads, simctl) = (try await appArchive(), Recorder(), FakeSimctl(devices: ["A", "B"]))
        StubProtocol.on(host) { _ in downloads.add("受け取り"); return (200, archive) }
        var open = ["A"]
        let model = makeModel(simctl) { open }
        model.receive(link())
        try await until("1 台目") { model.running != nil && !model.isLaunching }
        open = ["A", "B"]
        model.sync()
        try await until("2 台目") { simctl.targets(of: "launch") == ["A", "B"] && !model.isLaunching }
        model.sync()
        #expect(!model.isLaunching)
        #expect(downloads.all.count == 1, "受け取り済みのものを使う")
    }

    @Test func 開いている途中に続けて選んだら_最後のものだけを開く() async throws {
        trustServer()
        let (archive, downloads, simctl) = (try await appArchive(), Recorder(), FakeSimctl(devices: ["A"]))
        StubProtocol.on(host) { request in
            downloads.add(String(request.value(forHTTPHeaderField: "Authorization")?.last ?? "?"))
            return (200, archive)
        }
        let model = makeModel(simctl)
        for pr in 1 ... 3 { model.receive(link(pr: pr)) }
        try await until("最後の PR まで開く") { model.running?.displayTitle == "PR3" && !model.isLaunching }
        #expect(downloads.all == ["1", "3"])
    }

    @Test func 受け取れなければ_サーバーの理由を出し_端末には触らない() async throws {
        trustServer()
        StubProtocol.on(host) { _ in (410, Data(#"{"error":"このリンクは期限が切れています"}"#.utf8)) }
        let simctl = FakeSimctl(devices: ["A"])
        let model = makeModel(simctl) { ["A"] }
        model.receive(link())
        try await until("終わる") { model.notice != nil && !model.isLaunching }
        guard case let .failed(_, message) = model.notice else { Issue.record("失敗を出していない"); return }
        #expect(message == "このリンクは期限が切れています")
        #expect(model.launch == nil, "小皿を出したままにしない")
        #expect(simctl.targets(of: "install").isEmpty)
    }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var all: [String] { lock.withLock { values } }
    func add(_ value: String) { lock.withLock { values.append(value) } }
}
