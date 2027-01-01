import CoreGraphics
import Testing
@testable import AXSimCore

struct PaneGridTests {
    @Test(arguments: [(1, 1), (2, 2), (3, 2), (4, 2), (5, 3), (7, 4), (8, 4)])
    func putsMorePanesInTheUpperRow(count: Int, columns: Int) {
        #expect(PaneGrid(count: count, size: .zero, spacing: 0).columns == columns)
    }

    @Test func findsThePaneUnderThePointer() {
        let grid = PaneGrid(count: 3, size: CGSize(width: 210, height: 110), spacing: 10)
        #expect(grid.frame(at: 2) == CGRect(x: 0, y: 60, width: 100, height: 50))
        #expect(grid.index(at: CGPoint(x: 150, y: 20)) == 1)
        #expect(grid.index(at: CGPoint(x: 50, y: 80)) == 2)
        #expect(grid.index(at: CGPoint(x: 105, y: 20)) == nil, "間")
        #expect(grid.index(at: CGPoint(x: 150, y: 80)) == nil, "空きのマス")
    }
}
