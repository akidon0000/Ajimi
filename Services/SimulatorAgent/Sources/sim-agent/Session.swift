import Foundation
import SimBridge

/// 1 つのデモセッション。端末を整えて起動し、アプリを入れ、画面を流し、操作を受ける。
/// 画面は `FrameStream`、操作は `InputInjector` が受け持つ。
final class Session {
    struct Options {
        var deviceName: String?
        var deviceType: String?
        var appPath: String?
        var bundleID: String?
        var frames = FrameStream.Options()
    }

    enum Outgoing {
        case json([String: Any])
        case frame(Data)
        case video(H264Frame)
    }

    private let options: Options
    private let send: (Outgoing) -> Void
    private let lock = NSLock()
    private var stopped = false
    private var frames: FrameStream?
    private var input: InputInjector?
    private var wantsVideo = false

    private(set) var udid = ""

    init(options: Options, send: @escaping (Outgoing) -> Void) {
        self.options = options
        self.send = send
    }

    // MARK: - 開始と終了

    func start() throws {
        status("端末を用意している")
        let device = try DeviceCatalog.dedicatedDevice(name: options.deviceName, deviceType: options.deviceType)
        udid = device.udid
        try DeviceCatalog.useEnglishKeyboard(device)
        if try !DeviceCatalog.device(udid: udid).booted {
            status("端末を起動している")
            try simctl(["boot", udid])
        }
        try simctl(["bootstatus", udid])
        if let appPath = options.appPath {
            status("アプリを入れている")
            try simctl(["install", udid, appPath])
        }
        if let bundleID = options.bundleID ?? options.appPath.flatMap(Self.bundleID(ofAppAt:)) {
            status("アプリを起動している")
            try simctl(["launch", "--terminate-running-process", udid, bundleID])
        }

        let service = try AXSBSimulatorService(developerDir: developerDir())
        guard let simulator = service.device(withUDID: udid) else { throw ShellError(description: "端末が見つからない: \(udid)") }
        let input = try InputInjector(device: simulator)
        let frames = try FrameStream(
            device: simulator,
            options: options.frames,
            onScreen: { [weak self] width, height in self?.send(.json(["type": "screen", "width": width, "height": height])) },
            onFrame: { [weak self] jpeg in self?.send(.frame(jpeg)) },
            onVideo: { [weak self] frame in self?.send(.video(frame)) }
        )

        lock.lock()
        defer { lock.unlock() }
        guard !stopped else {
            input.invalidate()
            return
        }
        self.input = input
        self.frames = frames
        // start() で動き出してから H.264 を有効にする（動く前だと、最初のキーフレームが出ない）
        frames.start()
        frames.setVideo(wantsVideo)
    }

    func stop(reset: Bool) {
        lock.lock()
        stopped = true
        let frames = self.frames
        let input = self.input
        self.frames = nil
        self.input = nil
        lock.unlock()

        frames?.stop()
        input?.invalidate()
        if reset, !udid.isEmpty {
            _ = try? simctl(["shutdown", udid])
            _ = try? simctl(["erase", udid])
        }
    }

    func setVideo(_ enabled: Bool) {
        lock.lock()
        wantsVideo = enabled
        let frames = self.frames
        lock.unlock()
        frames?.setVideo(enabled)
    }

    func requestKeyframe() {
        lock.lock()
        let frames = self.frames
        lock.unlock()
        frames?.requestKeyframe()
    }

    func handleInput(_ message: [String: Any]) {
        lock.lock()
        let input = self.input
        lock.unlock()
        input?.handle(message) { [weak self] error in
            self?.send(.json(["type": "error", "message": "\(error)"]))
        }
    }

    private func status(_ message: String) {
        send(.json(["type": "status", "state": "starting", "message": message]))
    }

    private static func bundleID(ofAppAt path: String) -> String? {
        let plist = URL(fileURLWithPath: path).appendingPathComponent("Info.plist")
        guard let dictionary = NSDictionary(contentsOf: plist) else { return nil }
        return dictionary["CFBundleIdentifier"] as? String
    }
}
