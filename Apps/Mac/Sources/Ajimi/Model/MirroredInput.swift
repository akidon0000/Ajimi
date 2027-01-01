import AXSimCore
import CoreGraphics

/// 並べた画面のあいだで同期する操作。位置は画面に対する割合（0〜1）で持ち、機種が違っても同じ割合の位置を触る。
enum MirroredInput {
    case touchDown(CGPoint)
    case touchMove(CGPoint)
    case touchUp(CGPoint)
    case press(HardwareButton)
    case keyDown(UInt64)
    case keyUp(UInt64)
    case tapKey(UInt64)
    case volume(Int)
    case hinge(Double)
}

extension AppModel {
    /// 操作を、並べたほかの画面へ送る。同期を入れているときだけ、`PaneGroup` が `inputMirror` を働かせる。
    private func fraction(_ point: CGPoint) -> CGPoint {
        let size = screenSizePoints
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: point.x / size.width, y: point.y / size.height)
    }

    func mirrorTouchDown(_ point: CGPoint) {
        inputMirror?(.touchDown(fraction(point)))
    }

    func mirrorTouchMove(_ point: CGPoint) {
        inputMirror?(.touchMove(fraction(point)))
    }

    func mirrorTouchUp(_ point: CGPoint) {
        inputMirror?(.touchUp(fraction(point)))
    }

    /// 別の画面から届いた操作を、この端末に送る。ここからは、さらに別の画面へは送らない（`PaneGroup` が止める）。
    func applyMirrored(_ input: MirroredInput) {
        guard session != nil, touch != nil else { return }
        let size = screenSizePoints
        func point(_ fraction: CGPoint) -> CGPoint {
            CGPoint(x: fraction.x * size.width, y: fraction.y * size.height)
        }
        switch input {
        case .touchDown(let fraction): touchDown(at: point(fraction))
        case .touchMove(let fraction): touchMove(to: point(fraction))
        case .touchUp(let fraction): touchUp(at: point(fraction))
        case .press(let button): press(button)
        case .keyDown(let usage): keyDown(usage: usage)
        case .keyUp(let usage): keyUp(usage: usage)
        case .tapKey(let usage): tapKey(usage: usage)
        case .volume(let level): setVolume(to: level)
        case .hinge(let degrees): applyHinge(degrees)
        }
    }
}
