import AXSimCore
import SwiftUI

/// 画面をマス目に並べる。段をまたいでも同じビューのまま動くように、1 つの配置で扱う。
struct PaneGridLayout: Layout {
    var spacing: CGFloat
    /// つかんでいる画面の番号と、その左上の位置。マス目ではなく、カーソルについてくる。
    var lifted: (index: Int, origin: CGPoint)?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let grid = PaneGrid(count: subviews.count, size: bounds.size, spacing: spacing)
        for (index, subview) in subviews.enumerated() {
            let frame = grid.frame(at: index)
            let origin = lifted?.index == index ? lifted?.origin ?? frame.origin : frame.origin
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// 並べ替えのためにつかんでいる画面。
struct PaneDrag {
    let pane: AppModel
    /// つかんだときの並び。通り過ぎた画面が動いたままにならないよう、いつもここから入れ替える。
    let order: [AppModel]
    let startOrigin: CGPoint
    var translation = CGSize.zero

    var origin: CGPoint {
        CGPoint(x: startOrigin.x + translation.width, y: startOrigin.y + translation.height)
    }
}
