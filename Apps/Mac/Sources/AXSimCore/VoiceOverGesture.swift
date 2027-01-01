import CoreGraphics
import Foundation

/// 本物の VoiceOver を指で操作するジェスチャー。シミュレーターの中の VoiceOver に、指の動きとして送る。
/// トラックパッドで再現しにくい 2 本指の操作も、ボタン 1 つで送れるようにする。
public enum VoiceOverGesture: String, Sendable, CaseIterable, Codable {
    /// 右へフリック: 次の要素
    case next
    /// 左へフリック: 前の要素
    case previous
    /// ダブルタップ: 実行
    case activate
    /// 上へフリック: ローターの項目で上（調整可能な要素なら値を上げる）
    case rotorUp
    /// 下へフリック: ローターの項目で下（調整可能な要素なら値を下げる）
    case rotorDown
    /// 2 本指で右に回す: ローターの次の項目
    case rotorNext
    /// 2 本指で左に回す: ローターの前の項目
    case rotorPrevious
    /// 2 本指でこする: 戻る・閉じる
    case escape
    /// 2 本指でタップ: 読み上げを止める・続ける
    case pause
    /// 2 本指でダブルタップ: マジックタップ（電話に出る、再生と停止など）
    case magicTap
    /// 2 本指で上へスワイプ: 画面の先頭からすべて読み上げる
    case readAll
    /// 2 本指で下へスワイプ: 今の要素からすべて読み上げる
    case readFromHere

    public func perform(with input: TouchInput, screenSize: CGSize) async throws {
        let center = CGPoint(x: screenSize.width / 2, y: screenSize.height / 2)
        let distance = min(screenSize.width, screenSize.height) * 0.3
        if let swipe = swipeVector(distance: distance) {
            try await performSwipe(input: input, center: center, vector: swipe, screenSize: screenSize)
            return
        }
        let one = TouchInput.Fingers(center)
        let two = TouchInput.Fingers(CGPoint(x: center.x - 30, y: center.y), CGPoint(x: center.x + 30, y: center.y))
        switch self {
        case .activate: try await input.doubleTap(one, screenSize: screenSize)
        case .pause: try await input.tap(two, screenSize: screenSize)
        case .magicTap: try await input.doubleTap(two, screenSize: screenSize)
        case .escape: try await input.trace(Self.scrubPath(center: center, width: distance), screenSize: screenSize)
        case .rotorNext: try await input.trace(Self.rotationPath(center: center, radius: 50, clockwise: true), screenSize: screenSize)
        case .rotorPrevious: try await input.trace(Self.rotationPath(center: center, radius: 50, clockwise: false), screenSize: screenSize)
        default: break
        }
    }

    /// スワイプの向きと、指が 2 本か。
    private struct SwipeVector {
        var dx: CGFloat
        var dy: CGFloat
        var twoFingers: Bool
    }

    /// スワイプで表すジェスチャーの向きと、指が 2 本か。
    private func swipeVector(distance: CGFloat) -> SwipeVector? {
        switch self {
        case .next: SwipeVector(dx: distance, dy: 0, twoFingers: false)
        case .previous: SwipeVector(dx: -distance, dy: 0, twoFingers: false)
        case .rotorUp: SwipeVector(dx: 0, dy: -distance, twoFingers: false)
        case .rotorDown: SwipeVector(dx: 0, dy: distance, twoFingers: false)
        case .readAll: SwipeVector(dx: 0, dy: -distance, twoFingers: true)
        case .readFromHere: SwipeVector(dx: 0, dy: distance, twoFingers: true)
        default: nil
        }
    }

    private func performSwipe(input: TouchInput, center: CGPoint, vector: SwipeVector, screenSize: CGSize) async throws {
        func fingers(_ ratio: CGFloat) -> TouchInput.Fingers {
            let point = CGPoint(x: center.x + vector.dx * ratio, y: center.y + vector.dy * ratio)
            guard vector.twoFingers else { return TouchInput.Fingers(point) }
            return TouchInput.Fingers(CGPoint(x: point.x - 30, y: point.y), CGPoint(x: point.x + 30, y: point.y))
        }
        // 1 本指は素早くはじく（フリック）。2 本指はゆっくり動かす
        let duration: Duration = vector.twoFingers ? .milliseconds(250) : .milliseconds(120)
        try await input.swipe(from: fingers(-0.5), to: fingers(0.5), screenSize: screenSize, duration: duration)
    }

    /// 2 本指で「Z」を書くように左右に素早くこする。
    static func scrubPath(center: CGPoint, width: CGFloat) -> [TouchInput.Fingers] {
        let xs: [CGFloat] = [0, 0.5, 1, 0.5, 0, -0.5, -1, -0.5, 0, 0.5, 1]
        return xs.enumerated().map { index, x in
            let point = CGPoint(x: center.x + x * width / 2, y: center.y + CGFloat(index) * 3)
            return TouchInput.Fingers(CGPoint(x: point.x - 25, y: point.y), CGPoint(x: point.x + 25, y: point.y))
        }
    }

    /// 2 本指を中心のまわりに 90 度回す。
    static func rotationPath(center: CGPoint, radius: CGFloat, clockwise: Bool) -> [TouchInput.Fingers] {
        let steps = 12
        return (0...steps).map { step in
            let angle = (clockwise ? 1.0 : -1.0) * Double.pi / 2 * Double(step) / Double(steps)
            let dx = radius * cos(angle)
            let dy = radius * sin(angle)
            return TouchInput.Fingers(CGPoint(x: center.x - dx, y: center.y - dy), CGPoint(x: center.x + dx, y: center.y + dy))
        }
    }
}
