import CoreGraphics

/// 画面の表示と、押した場所の計算
public enum ScreenGeometry {
    /// 表示の中の位置を、画面に対する 0〜1 の割合に直す。外にはみ出したら端に寄せる
    public static func ratio(of point: CGPoint, in size: CGSize) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        return clamp(CGPoint(x: point.x / size.width, y: point.y / size.height))
    }

    /// 縦横の比を保って、枠の中に収まる一番大きな大きさ
    public static func fit(_ size: CGSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    static func clamp(_ point: CGPoint) -> CGPoint { CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1)) }
}

/// 端末に送る指の動き。位置は画面に対する 0〜1 の割合
public enum TouchEvent: Equatable, Sendable {
    case down(CGPoint), move(CGPoint), up(CGPoint)
}

/// トラックパッドのスクロールを、1 本の指でなぞる動きに直す
public struct ScrollFinger: Sendable {
    private var position: CGPoint?
    public init() {}

    public mutating func began(at point: CGPoint) -> [TouchEvent] {
        defer { position = point }
        return ended() + [.down(point)]
    }

    public mutating func moved(by delta: CGSize, in size: CGSize, at point: CGPoint) -> [TouchEvent] {
        guard let current = position else { return began(at: point) }
        guard size.width > 0, size.height > 0 else { return [] }
        let next = ScreenGeometry.clamp(CGPoint(x: current.x + delta.width / size.width, y: current.y + delta.height / size.height))
        position = next
        return [.move(next)]
    }

    public mutating func ended() -> [TouchEvent] {
        defer { position = nil }
        return position.map { [.up($0)] } ?? []
    }
}

/// 端末に送るキー。番号は HID の keyboard page の usage code
public enum KeyEvent: Hashable, Sendable {
    case down(UInt64), up(UInt64)
    /// 押して離すまでを続けて送る
    case tap(UInt64)
}

/// 端末で押したままになっているキーを覚え、離し忘れを防ぐ
public struct KeyState: Sendable {
    public static let capsLock: UInt64 = 0x39
    private var pressed: Set<UInt64> = []
    public init() {}

    public mutating func down(_ key: UInt64, withCommand: Bool) -> KeyEvent? {
        // Command を押している間は、離した知らせが macOS から来ない
        if withCommand { return .tap(key) }
        return pressed.insert(key).inserted ? .down(key) : nil
    }

    public mutating func up(_ key: UInt64) -> KeyEvent? { pressed.remove(key).map { .up($0) } }

    /// 修飾キーは、押したときも離したときも同じ知らせで届く
    public mutating func modifier(_ key: UInt64) -> KeyEvent? {
        if key == Self.capsLock { return .tap(key) }
        return up(key) ?? down(key, withCommand: false)
    }

    public mutating func releaseAll() -> [KeyEvent] {
        defer { pressed = [] }
        return pressed.map { .up($0) }
    }
}
