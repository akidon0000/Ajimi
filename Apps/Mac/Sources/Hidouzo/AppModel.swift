import AppKit
import HidouzoKit
import Observation

@MainActor @Observable
final class AppModel {
    enum State: Equatable {
        case idle
        /// 初めてのサーバーなので、開いてよいか聞いている
        case confirming(OpenRequest)
        case working(OpenRequest, Step)
        case done(OpenRequest, Device)
        case failed(OpenRequest?, String)
    }

    private(set) var state: State = .idle
    private(set) var devices: [Device] = []
    private(set) var devicesError: String?
    private(set) var trustedServers: [String]
    /// 選んだ端末。nil なら自動で選ぶ
    var preferredDevice: String? { didSet { defaults.set(preferredDevice, forKey: "preferredDevice") } }

    private let defaults = UserDefaults.standard
    private let launcher = Launcher()
    /// 動いている間に届いたリンク。終わってから、最後のものだけを開く
    private var next: OpenRequest?

    init() {
        trustedServers = defaults.stringArray(forKey: "trustedServers") ?? []
        preferredDevice = defaults.string(forKey: "preferredDevice")
    }

    func loadDevices() async {
        do {
            devices = try await Simulator().devices()
            devicesError = nil
        } catch { devicesError = error.localizedDescription }
    }

    func receive(_ url: URL) {
        NSApp.activate()
        do {
            let request = try OpenRequest(url: url)
            if case .working = state { next = request } else { consider(request) }
        } catch {
            if case .working = state { return }
            state = .failed(nil, error.localizedDescription)
        }
    }

    func trust(_ request: OpenRequest) {
        trustedServers.append(request.server.absoluteString)
        defaults.set(trustedServers, forKey: "trustedServers")
        start(request)
    }

    func forget(_ server: String) {
        trustedServers.removeAll { $0 == server }
        defaults.set(trustedServers, forKey: "trustedServers")
    }

    func cancel() { state = .idle }

    func openPage(_ request: OpenRequest) {
        NSWorkspace.shared.open(request.server.appending(path: "pr/\(request.pullRequest)/mac"))
    }

    private func consider(_ request: OpenRequest) {
        if trustedServers.contains(request.server.absoluteString) { start(request) } else { state = .confirming(request) }
    }

    private func start(_ request: OpenRequest) {
        state = .working(request, .download)
        Task {
            do {
                let device = try await launcher.open(request, preferredDevice: preferredDevice) { step in
                    await MainActor.run { self.state = .working(request, step) }
                }
                state = .done(request, device)
            } catch { state = .failed(request, error.localizedDescription) }
            await loadDevices()
            if let request = next {
                next = nil
                consider(request)
            }
        }
    }
}
