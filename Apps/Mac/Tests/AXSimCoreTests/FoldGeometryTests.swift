import CoreGraphics
import Testing
@testable import AXSimCore

struct FoldGeometryTests {
    private func fold(_ degrees: Double) -> FoldGeometry {
        FoldGeometry(degrees: degrees, closedSize: CGSize(width: 514, height: 706), openSize: CGSize(width: 984, height: 703), thickness: 31)
    }

    @Test func keepsTheBodyCenteredWhenClosedAndOpen() {
        #expect(fold(0).hingeX == -257)
        #expect(abs(fold(180).hingeX) < 0.001)
    }

    @Test func swingsTheCoverFromRightToLeft() {
        #expect(abs(fold(0).project(CGPoint(x: 514, y: 0), on: .coverFront).x - 257) < 0.001)
        #expect(abs(fold(180).project(CGPoint(x: 492, y: 0), on: .coverBack).x + 492) < 0.001)
        let top = fold(60).project(CGPoint(x: 400, y: 300), on: .coverFront).y
        let bottom = fold(60).project(CGPoint(x: 400, y: -300), on: .coverFront).y
        #expect(top - bottom > 600, "手前に来ると大きく見える")
    }

    @Test func showsTheEdgeOnlyWhileFolding() {
        // 開く途中は、表紙の表と裏が厚みのぶんだけずれて見える
        let edge = fold(80).project(CGPoint(x: 400, y: 0), on: .coverBack).x - fold(80).project(CGPoint(x: 400, y: 0), on: .coverFront).x
        #expect(edge > 25)
        #expect(fold(0).tilt == 0 && abs(fold(180).tilt) < 0.001)
    }

    @Test(arguments: [0.0, 20, 60, 120, 150, 180])
    func findsThePointUnderThePointer(degrees: Double) throws {
        let fold = fold(degrees)
        let point = CGPoint(x: 300, y: -200)
        let hit = try #require(fold.hit(fold.project(point, on: fold.coverFace)))
        #expect(hit.face == fold.coverFace)
        #expect(abs(hit.point.x - point.x) < 0.01 && abs(hit.point.y - point.y) < 0.01)
    }

    @Test func seesTheBaseNextToTheCover() throws {
        let fold = fold(120)
        #expect(try #require(fold.hit(fold.project(CGPoint(x: 200, y: 50), on: .base))).face == .base)
        #expect(fold.hit(CGPoint(x: 2000, y: 0)) == nil)
    }
}
