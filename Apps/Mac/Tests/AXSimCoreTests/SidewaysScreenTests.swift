import CoreGraphics
import Testing
@testable import AXSimCore

struct SidewaysScreenTests {
    private let screen = SidewaysScreen(nativeSize: CGSize(width: 669, height: 951))

    @Test func turnsFramesAndTouchesBackAndForth() {
        let frame = CGRect(x: 348, y: 16, width: 64, height: 60)
        let upright = screen.upright(frame)
        #expect(upright == CGRect(x: 875, y: 348, width: 60, height: 64), "右の端に出る")
        #expect(screen.native(CGPoint(x: upright.midX, y: upright.midY)) == CGPoint(x: frame.midX, y: frame.midY))
    }

    @Test func keepsFramesThatAreAlreadyUpright() {
        let root = AXNode(id: "1", frame: CGRect(x: 0, y: 0, width: 669, height: 951), children: [AXNode(id: "2", frame: CGRect(x: 340, y: 304, width: 527, height: 52))])
        let turned = screen.upright(root: root)
        #expect(turned.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
        #expect(turned.children[0].frame == root.children[0].frame)
    }

    @Test func givesTheRootTheSizeOfTheInnerScreen() {
        let root = AXNode(id: "1", frame: CGRect(x: 0, y: 0, width: 466, height: 678), children: [AXNode(id: "2", frame: CGRect(x: 0, y: 0, width: 10, height: 20))])
        let turned = screen.upright(root: root)
        #expect(turned.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
        #expect(turned.children[0].frame == CGRect(x: 931, y: 0, width: 20, height: 10))
    }
}
