import AXSimBridge
import CoreGraphics
import Foundation

/// シミュレーターに指の操作とハードウェアのボタンを送る（dtuhidd 経由、ax-simulator の ADR 0013）。
/// 座標は端末のポイント単位。`screenSize` で 0〜1 の割合に直して送る。
public final class TouchInput: @unchecked Sendable {
    private let client: AXSBHIDClient
    private let lock = NSLock()
    private var screenID: UInt64 = 1
    private var sideways = false

    /// 触る画面を選ぶ。横倒しに描かれる画面では、指の位置を画面の向きに合わせて送る。
    public func target(screenID: Int, isSideways: Bool) {
        lock.withLock {
            self.screenID = UInt64(screenID)
            sideways = isSideways
        }
    }

    public init(session: SimulatorSession) throws {
        do {
            client = try AXSBHIDClient(device: session.bridgeDevice)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }

    deinit {
        client.invalidate()
    }

    /// 先に dtuhidd へつなぎ、準備ができるまで待つ（1.5〜13 秒ほど止まるので、メインスレッドから呼ばない）。
    /// 送信のロックは持たないので、準備のあいだもタッチはすぐ戻る（送信は準備ができてから流れる）。
    public func prepare() throws {
        try client.prepare()
    }

    /// 指の口だけ、ボタンの口だけ、キーボードの口だけを先につなぎ、準備ができるまで待つ。
    /// 口ごとに準備に時間がかかるので、MCP のツールは使う口だけを待つ。
    public func prepareTouch() throws {
        try client.prepareTouch()
    }

    public func prepareButtons() throws {
        try client.prepareButtons()
    }

    public func prepareKeyboard() throws {
        try client.prepareKeyboard()
    }

    /// それまでに送ったものが、dtuhidd へ送り終わるまで待つ。
    public func waitUntilSent() {
        client.waitUntilSent()
    }

    /// マウスの操作をそのまま指として送る（押す・動かす・離す）。
    public func touchDown(at point: CGPoint, screenSize: CGSize) throws {
        try send(Fingers(point), .down, screenSize: screenSize)
    }

    public func touchMove(to point: CGPoint, screenSize: CGSize) throws {
        try send(Fingers(point), .move, screenSize: screenSize)
    }

    public func touchUp(at point: CGPoint, screenSize: CGSize) throws {
        try send(Fingers(point), .up, screenSize: screenSize)
    }

    /// 指 1 本または 2 本の状態。
    public struct Fingers: Sendable {
        public var one: CGPoint
        public var two: CGPoint?

        public init(_ one: CGPoint, _ two: CGPoint? = nil) {
            self.one = one
            self.two = two
        }
    }

    enum Phase: UInt64 {
        case down = 0
        case move = 1
        case up = 2
    }

    // MARK: - 指

    func send(_ fingers: Fingers, _ phase: Phase, screenSize: CGSize) throws {
        guard screenSize.width > 0, screenSize.height > 0 else { return }
        func normalize(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: min(max(point.x / screenSize.width, 0), 1),
                y: min(max(point.y / screenSize.height, 0), 1)
            )
        }
        try lock.withLock {
            func place(_ point: CGPoint) -> CGPoint {
                let point = normalize(point)
                return sideways ? CGPoint(x: point.y, y: 1 - point.x) : point
            }
            try client.sendTouchPointOne(
                place(fingers.one),
                pointTwo: place(fingers.two ?? .zero),
                hasPointTwo: fingers.two != nil,
                eventType: phase.rawValue,
                edge: 0,
                screenID: screenID
            )
        }
    }

    public func tap(_ fingers: Fingers, screenSize: CGSize, hold: Duration = .milliseconds(60)) async throws {
        try send(fingers, .down, screenSize: screenSize)
        try await Task.sleep(for: hold)
        try send(fingers, .up, screenSize: screenSize)
    }

    public func tap(at point: CGPoint, screenSize: CGSize) async throws {
        try await tap(Fingers(point), screenSize: screenSize)
    }

    public func doubleTap(_ fingers: Fingers, screenSize: CGSize) async throws {
        try await tap(fingers, screenSize: screenSize, hold: .milliseconds(40))
        try await Task.sleep(for: .milliseconds(90))
        try await tap(fingers, screenSize: screenSize, hold: .milliseconds(40))
    }

    public func longPress(at point: CGPoint, screenSize: CGSize, duration: Duration = .seconds(1)) async throws {
        try await tap(Fingers(point), screenSize: screenSize, hold: duration)
    }

    /// 指を `from` から `to` へ動かす。2 本指なら両方を同じだけ動かす。
    public func swipe(from start: Fingers, to end: Fingers, screenSize: CGSize, duration: Duration = .milliseconds(250)) async throws {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        let steps = max(6, Int(seconds * 60))
        try send(start, .down, screenSize: screenSize)
        for step in 1...steps {
            try await Task.sleep(for: .milliseconds(16))
            let ratio = Double(step) / Double(steps)
            try send(Self.interpolate(start, end, ratio), .move, screenSize: screenSize)
        }
        try send(end, .up, screenSize: screenSize)
    }

    /// 指の道筋をそのままなぞる（2 本指でこする、回すなど）。
    public func trace(_ path: [Fingers], screenSize: CGSize, stepInterval: Duration = .milliseconds(16)) async throws {
        guard let first = path.first, let last = path.last else { return }
        try send(first, .down, screenSize: screenSize)
        for fingers in path.dropFirst().dropLast() {
            try await Task.sleep(for: stepInterval)
            try send(fingers, .move, screenSize: screenSize)
        }
        try await Task.sleep(for: stepInterval)
        try send(last, .up, screenSize: screenSize)
    }

    static func interpolate(_ start: Fingers, _ end: Fingers, _ ratio: Double) -> Fingers {
        func mix(_ first: CGPoint, _ second: CGPoint) -> CGPoint {
            CGPoint(x: first.x + (second.x - first.x) * ratio, y: first.y + (second.y - first.y) * ratio)
        }
        let two: CGPoint? = if let startTwo = start.two, let endTwo = end.two {
            mix(startTwo, endTwo)
        } else {
            nil
        }
        return Fingers(mix(start.one, end.one), two)
    }

    // MARK: - キーボード

    /// キーボードのキーを押す・離す（HID の keyboard page の usage code）。
    public func sendKey(usageCode: UInt64, down: Bool) throws {
        try lock.withLock {
            try client.sendKeyboardUsage(usageCode, down: down)
        }
    }

    /// キーを 1 回押して離す。`shift` なら Shift を押しながら。
    public func pressKey(usageCode: UInt64, shift: Bool = false) async throws {
        if shift {
            try sendKey(usageCode: KeyboardUsage.leftShift, down: true)
        }
        try sendKey(usageCode: usageCode, down: true)
        try await Task.sleep(for: .milliseconds(30))
        try sendKey(usageCode: usageCode, down: false)
        if shift {
            try sendKey(usageCode: KeyboardUsage.leftShift, down: false)
        }
        try await Task.sleep(for: .milliseconds(30))
    }

    /// 文字列をハードウェアキーボードで打つ。打てない文字があれば、何も打たずにその文字を返す。
    public func type(_ text: String) async throws -> Character? {
        let strokes = text.map { ($0, KeyboardUsage.keystroke(for: $0)) }
        if let missing = strokes.first(where: { $0.1 == nil }) {
            return missing.0
        }
        for case let (_, stroke?) in strokes {
            try await pressKey(usageCode: stroke.usage, shift: stroke.shift)
        }
        return nil
    }

    // MARK: - ボタン

    /// ボタンを押す、離す。押している長さも端末に伝わる。
    public func sendButton(usagePage: UInt64, usage: UInt64, down: Bool) throws {
        try lock.withLock { try client.sendButtonUsagePage(usagePage, usageCode: usage, down: down) }
    }

    /// 折りたためる端末を開閉する。0 で閉じ、180 で開ききる。
    public func setHinge(degrees: Double) throws {
        try client.sendHingeAngle(degrees)
    }

    public func press(_ button: HardwareButton, hold: Duration = .milliseconds(100)) async throws {
        try lock.withLock {
            try client.sendButtonUsagePage(button.usagePage, usageCode: button.usageCode, down: true)
        }
        try await Task.sleep(for: hold)
        try lock.withLock {
            try client.sendButtonUsagePage(button.usagePage, usageCode: button.usageCode, down: false)
        }
    }
}

/// 端末のボタン。HID の consumer page（0x0C）の usage で送る。
public enum HardwareButton: String, Sendable, CaseIterable, Codable {
    case home
    case lock
    case volumeUp
    case volumeDown

    var usagePage: UInt64 {
        0x0C
    }

    var usageCode: UInt64 {
        switch self {
        case .home: 0x40
        case .lock: 0x30
        case .volumeUp: 0xE9
        case .volumeDown: 0xEA
        }
    }
}
