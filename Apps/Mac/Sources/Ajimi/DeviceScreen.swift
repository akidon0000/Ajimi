import AXSimCore
import Foundation
import AjimiKit
import Observation

/// 窓の中に出している Simulator 1 台。画面を受け取り、指とキーを送る（AXSimCore を使う。ADR 0033）
@MainActor @Observable
final class DeviceScreen {
    enum Touch { case preparing, ready, unavailable }

    let device: Device
    let stream: ScreenStream
    private(set) var pixelSize: CGSize
    private(set) var touch: Touch = .preparing
    /// 画面の上に重ねて出す知らせ
    var message: String?
    /// 絵が変わったときに、表示を描き直す
    @ObservationIgnored var onFrame: (() -> Void)?

    private var recording: ScreenRecording?
    var isRecording: Bool { recording != nil }

    @ObservationIgnored private let session: SimulatorSession
    @ObservationIgnored private var input: TouchInput?
    @ObservationIgnored private var keys = KeyState()
    @ObservationIgnored private var monitor: Task<Void, Never>?

    init(_ device: Device) async throws {
        self.device = device
        let (session, stream) = try await Self.connect(device.id)
        self.session = session
        self.stream = stream
        pixelSize = stream.pixelSize
        stream.start { [weak self] in Task { @MainActor in self?.frameChanged() } }
        watchDevice()
    }

    func stop() {
        releaseKeys()
        monitor?.cancel()
        if let recording { Task { await recording.stop() } }
        recording = nil
        stream.stop()
        input = nil
        onFrame = nil
    }

    // MARK: - 指、キー、ボタン

    func send(_ events: [TouchEvent]) {
        guard let input, touch != .unavailable else { return }
        // 位置は割合で持っているので、画面の大きさを 1 として渡す
        let unit = CGSize(width: 1, height: 1)
        report {
            for event in events {
                switch event {
                case let .down(point): try input.touchDown(at: point, screenSize: unit)
                case let .move(point): try input.touchMove(to: point, screenSize: unit)
                case let .up(point): try input.touchUp(at: point, screenSize: unit)
                }
            }
        }
    }

    func keyDown(_ macKey: UInt16, withCommand: Bool) { send(KeyboardUsage.usage(forMacKeyCode: macKey).flatMap { keys.down($0, withCommand: withCommand) }) }
    func keyUp(_ macKey: UInt16) { send(KeyboardUsage.usage(forMacKeyCode: macKey).flatMap { keys.up($0) }) }
    func modifierChanged(_ macKey: UInt16) { send(KeyboardUsage.usage(forMacKeyCode: macKey).flatMap { keys.modifier($0) }) }
    func releaseKeys() { keys.releaseAll().forEach { send($0) } }

    func pressHome() {
        guard let input else { return }
        Task { do { try await input.press(.home) } catch { message = error.localizedDescription } }
    }

    private func send(_ event: KeyEvent?) {
        guard let event, let input, touch != .unavailable else { return }
        switch event {
        case let .down(key): report { try input.sendKey(usageCode: key, down: true) }
        case let .up(key): report { try input.sendKey(usageCode: key, down: false) }
        case let .tap(key): Task { do { try await input.pressKey(usageCode: key) } catch { message = error.localizedDescription } }
        }
    }

    private func report(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }

    // MARK: - 撮る

    func takeScreenshot() {
        let file = captureFile("png")
        Task {
            do {
                try await Simctl().screenshot(udid: device.id, to: file)
                saved()
            } catch { message = error.localizedDescription }
        }
    }

    func toggleRecording() {
        if let recording {
            Task {
                await recording.stop()
                self.recording = nil
                saved()
            }
        } else {
            do { recording = try Simctl().startRecording(udid: device.id, to: captureFile("mp4")) } catch { message = error.localizedDescription }
        }
    }

    private func saved() {
        let notice = "デスクトップに保存しました"
        message = notice
        Task {
            try? await Task.sleep(for: .seconds(3))
            // その間に出た別の知らせは消さない
            if message == notice { message = nil }
        }
    }

    private func captureFile(_ type: String) -> URL {
        let time = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", locale: .init(identifier: "en_US_POSIX"), timeZone: .current, calendar: .init(identifier: .gregorian)))
        return URL.desktopDirectory.appending(path: "Ajimi \(device.name) \(time).\(type)")
    }

    // MARK: - つなぐ

    /// 起動した直後は、画面がまだ無いことがあるので少し待つ
    private nonisolated static func connect(_ id: String) async throws -> (SimulatorSession, ScreenStream) {
        var failure: any Error = AjimiError("画面を受け取れませんでした。")
        for _ in 0 ..< 20 {
            do {
                let session = try SimulatorSession(udid: id, service: SimulatorService.shared.get())
                let stream = try ScreenStream(session: session)
                if stream.pixelSize.width > 0 { return (session, stream) }
            } catch { failure = error }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw failure
    }

    /// 指の口は、つながるまで数秒から十数秒かかる。その間のタップは、つながってから届く
    /// 起動が終わってから呼ぶ。途中だと、送り先がまだ無い
    func enableTouch() {
        do {
            let input = try TouchInput(session: session)
            self.input = input
            Task {
                do {
                    try await Task.detached { try input.prepare() }.value
                    touch = .ready
                } catch { touchFailed(error) }
            }
        } catch { touchFailed(error) }
    }

    private func touchFailed(_ error: any Error) {
        NSLog("指を送る準備に失敗: %@", error.localizedDescription)
        touch = .unavailable
        message = "この窓からは操作できません。メニューの「端末」から、Xcode の画面で開いてください。"
    }

    private func frameChanged() {
        let size = stream.pixelSize
        if size != pixelSize { pixelSize = size }
        onFrame?()
    }

    private func watchDevice() {
        monitor = Task { [weak self, id = device.id] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                let booted = await Task.detached { (try? SimulatorService.shared.get())?.device(udid: id)?.isBooted ?? false }.value
                guard !Task.isCancelled, let self else { return }
                if !booted {
                    self.touch = .unavailable
                    self.message = "Simulator が終了しました。最新のビルドで開き直してください。"
                    return
                }
            }
        }
    }
}
