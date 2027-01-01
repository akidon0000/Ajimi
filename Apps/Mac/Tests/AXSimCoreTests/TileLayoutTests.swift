@testable import AXSimCore
import Testing

struct TileLayoutTests {
    private func items(_ ids: String..., rows: [String: Int] = [:]) -> [TileLayout.Item] {
        ids.map { TileLayout.Item(id: $0, rows: rows[$0] ?? 1) }
    }

    @Test("1 マスの項目を左上から順に、列を埋めて置く")
    func fillsRowsInOrder() {
        let placements = TileLayout.place(items("a", "b", "c", "d", "e"), columns: 4)
        #expect(placements.map { [$0.column, $0.row] } == [[0, 0], [1, 0], [2, 0], [3, 0], [0, 1]])
    }

    @Test("2 マスの項目は縦に 2 つ分使い、後の項目は空いたところへ入る")
    func tallItemsReserveTwoRows() {
        let placements = TileLayout.place(items("tall", "a", "b", "c", rows: ["tall": 2]), columns: 2)
        #expect(placements.first { $0.id == "tall" } == TileLayout.Placement(id: "tall", column: 0, row: 0, rows: 2))
        #expect(placements.first { $0.id == "a" }.map { [$0.column, $0.row] } == [1, 0])
        #expect(placements.first { $0.id == "b" }.map { [$0.column, $0.row] } == [1, 1])
        #expect(placements.first { $0.id == "c" }.map { [$0.column, $0.row] } == [0, 2])
    }

    @Test("どの項目も同じマスを重ねない")
    func neverOverlaps() {
        let list = items("v", "t", "a", "b", "c", "d", "e", "f", rows: ["v": 2, "t": 2])
        let placements = TileLayout.place(list, columns: 4)
        var seen = Set<String>()
        for placement in placements {
            for row in placement.row..<placement.row + placement.rows {
                #expect(seen.insert("\(row),\(placement.column)").inserted)
            }
        }
        #expect(placements.count == list.count)
    }

    @Test("マスから、そこを使っている項目を引ける")
    func looksUpByCell() {
        let placements = TileLayout.place(items("tall", "a", rows: ["tall": 2]), columns: 2)
        #expect(TileLayout.id(atColumn: 0, row: 1, in: placements) == "tall")
        #expect(TileLayout.id(atColumn: 1, row: 0, in: placements) == "a")
        #expect(TileLayout.id(atColumn: 1, row: 1, in: placements) == nil)
    }
}
