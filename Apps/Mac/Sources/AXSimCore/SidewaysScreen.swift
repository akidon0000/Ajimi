import CoreGraphics

/// 横倒しに描かれる画面。時計回りに 90 度回すと、正しい向きになる（開いた iPhone Duo の内側）。
/// タッチとホーム画面のツリーの座標は横倒しのままなので、ここで正しい向きと行き来する。
public struct SidewaysScreen: Equatable, Sendable {
    /// 横倒しのままの大きさ（ポイント）。
    public var nativeSize: CGSize

    public init(nativeSize: CGSize) {
        self.nativeSize = nativeSize
    }

    public var size: CGSize {
        CGSize(width: nativeSize.height, height: nativeSize.width)
    }

    public func upright(_ rect: CGRect) -> CGRect {
        CGRect(x: nativeSize.height - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
    }

    public func native(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.y, y: nativeSize.height - point.x)
    }

    func upright(_ node: AXNode) -> AXNode {
        var node = node
        node.frame = upright(node.frame)
        node.children = node.children.map { upright($0) }
        return node
    }

    /// ツリーの座標が、もう正しい向きになっているか。
    /// アプリは根に内側の画面の大きさが入り、中は正しい向きになっている。ホーム画面は根が外側の大きさで、中は横倒しのまま（iOS 27.1）。
    func isUpright(root: AXNode) -> Bool {
        let root = root.frame.size
        return [nativeSize, size].contains { abs($0.width - root.width) < 1 && abs($0.height - root.height) < 1 }
    }

    /// 根には、向きを直した画面の大きさを入れる。
    func upright(root: AXNode) -> AXNode {
        var root = isUpright(root: root) ? root : upright(root)
        root.frame = CGRect(origin: .zero, size: size)
        return root
    }
}
