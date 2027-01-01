@testable import AXSimCore
import CoreGraphics
import Foundation
import Testing

struct VoiceOverOrderTests {
    private func leaf(_ id: String, y: CGFloat = 0) -> AXNode {
        AXNode(id: id, label: id, frame: CGRect(x: 0, y: y, width: 100, height: 44))
    }

    @Test("葉を深さ優先で並べる")
    func ordersLeavesDepthFirst() {
        let root = AXNode(id: "app", children: [
            leaf("a"),
            AXNode(id: "group", children: [leaf("b"), leaf("c")]),
            leaf("d")
        ])
        let order = VoiceOverOrder(snapshot: AXSnapshot(root: root))
        #expect(order.stops.map(\.id) == ["a", "b", "c", "d"])
    }

    @Test("ナビゲーション順があればそれに従う")
    func followsNavigationOrder() {
        let root = AXNode(id: "app", navigationOrder: ["c", "a"], children: [leaf("a"), leaf("b"), leaf("c")])
        let order = VoiceOverOrder(snapshot: AXSnapshot(root: root))
        #expect(order.stops.map(\.id) == ["c", "a"])
        #expect(order.unreachable.map(\.id) == ["b"])
    }

    @Test("大きさが無い要素は飛ばす")
    func skipsZeroSizedElements() {
        let hidden = AXNode(id: "hidden", label: "x", frame: .zero)
        let root = AXNode(id: "app", children: [leaf("a"), hidden])
        let order = VoiceOverOrder(snapshot: AXSnapshot(root: root))
        #expect(order.stops.map(\.id) == ["a"])
        #expect(order.unreachable.isEmpty)
    }

    @Test("根だけのツリーにストップは無い")
    func rootOnlyHasNoStops() {
        let order = VoiceOverOrder(snapshot: AXSnapshot(root: AXNode(id: "app", frame: CGRect(x: 0, y: 0, width: 100, height: 100))))
        #expect(order.stops.isEmpty)
    }

    @Test("ID から並びの位置と要素を引ける")
    func looksUpByID() {
        let root = AXNode(id: "app", children: [
            leaf("a"),
            AXNode(id: "group", children: [leaf("b"), leaf("c")])
        ])
        let snapshot = AXSnapshot(root: root)
        let order = VoiceOverOrder(snapshot: snapshot)
        #expect(order.index(of: "c") == 2)
        #expect(order.index(of: "group") == nil)
        #expect(snapshot.node(id: "group")?.children.count == 2)
        #expect(snapshot.node(id: "b")?.label == "b")
        #expect(snapshot.node(id: "missing") == nil)
        #expect(snapshot.allNodes.map(\.id) == ["app", "a", "group", "b", "c"])
    }

    @Test("同じ ID が 2 度出たら、先に出たほうを使う")
    func keepsFirstOfDuplicateIDs() {
        let first = AXNode(id: "x", label: "first", frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let second = AXNode(id: "x", label: "second", frame: CGRect(x: 0, y: 20, width: 10, height: 10))
        let snapshot = AXSnapshot(root: AXNode(id: "app", children: [first, AXNode(id: "group", children: [second])]))
        #expect(snapshot.node(id: "x")?.label == "first")
        #expect(VoiceOverOrder(snapshot: snapshot).index(of: "x") == 0)
    }

    @Test("書き出して読み直しても、ID で引ける")
    func lookupSurvivesCoding() throws {
        let snapshot = AXSnapshot(root: AXNode(id: "app", children: [leaf("a")]), assistiveFocusID: "a")
        let decoded = try JSONDecoder().decode(AXSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.node(id: "a")?.label == "a")
        #expect(decoded.assistiveFocusID == "a")
    }
}
