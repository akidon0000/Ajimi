import CoreGraphics

/// 端末の画面を並べるマス目。2 台までは横に並べ、3 台からは 2 段にして、上の段を多めにする。
public struct PaneGrid: Equatable, Sendable {
    public var count: Int
    public var size: CGSize
    public var spacing: CGFloat

    public init(count: Int, size: CGSize, spacing: CGFloat) {
        self.count = count
        self.size = size
        self.spacing = spacing
    }

    public var columns: Int {
        max(1, count <= 2 ? count : (count + 1) / 2)
    }

    /// 最後の段が短いときも、上の段と同じ幅にする。
    public func frame(at index: Int) -> CGRect {
        let rows = max(1, (count + columns - 1) / columns)
        let width = max(0, (size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let height = max(0, (size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows))
        return CGRect(
            x: CGFloat(index % columns) * (width + spacing), y: CGFloat(index / columns) * (height + spacing),
            width: width, height: height
        )
    }

    /// その位置にある画面の番号。間や空きのマスでは nil。
    public func index(at point: CGPoint) -> Int? {
        (0..<count).first { frame(at: $0).contains(point) }
    }
}
