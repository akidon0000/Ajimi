import Foundation

/// VoiceOver が 1 本指の左右スワイプで止まる要素（ストップ）の並び。
///
/// 決め方:
/// - 根から深さ優先で辿る。子の順は `navigationOrder`（iOS の AXChildrenInNavigationOrder）があればそれ、無ければ `children`。
/// - 子を持たない要素をストップにする。iOS の翻訳ツリーでは、アクセシビリティ要素だけが葉になるため。
/// - 大きさが 0 の要素は画面に無いので飛ばす。
public struct VoiceOverOrder: Sendable {
    public let stops: [AXNode]
    /// ツリーにはあるが、ナビゲーション順から辿れない葉。スワイプで行けない。
    public let unreachable: [AXNode]
    /// ID から並びの位置を引く表。カーソルの位置は描くたびに引くので、作ったときに組んでおく。
    private let indexByID: [String: Int]

    public init(snapshot: AXSnapshot) {
        var stops = [AXNode]()
        var visited = Set<String>()

        func orderedChildren(of node: AXNode) -> [AXNode] {
            guard let order = node.navigationOrder, !order.isEmpty else { return node.children }
            let byID = Dictionary(node.children.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return order.compactMap { byID[$0] }
        }

        func visit(_ node: AXNode, isRoot: Bool) {
            guard visited.insert(node.id).inserted else { return }
            let children = orderedChildren(of: node)
            if children.isEmpty {
                if !isRoot, node.frame.width > 0, node.frame.height > 0 {
                    stops.append(node)
                }
                return
            }
            children.forEach { visit($0, isRoot: false) }
        }
        visit(snapshot.root, isRoot: true)

        let reachable = Set(stops.map(\.id))
        unreachable = snapshot.allNodes.filter { node in
            node.children.isEmpty && node.id != snapshot.root.id && !reachable.contains(node.id)
                && node.frame.width > 0 && node.frame.height > 0
        }
        self.stops = stops
        indexByID = Dictionary(stops.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func index(of id: String) -> Int? {
        indexByID[id]
    }
}
