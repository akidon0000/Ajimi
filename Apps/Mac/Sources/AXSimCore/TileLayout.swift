import Foundation

/// 同じ幅のマスを並べる格子の配置（コントロールセンターの並べ替えに使う）。
/// 並んだ順に、左上から空いている最初の場所へ置く。高さが 2 マスの項目は、縦に 2 つ分を使う。
public enum TileLayout {
    public struct Item: Equatable, Sendable {
        public let id: String
        /// 縦に使うマスの数（1 か 2）。
        public let rows: Int

        public init(id: String, rows: Int = 1) {
            self.id = id
            self.rows = rows
        }
    }

    public struct Placement: Equatable, Sendable {
        public let id: String
        public let column: Int
        public let row: Int
        public let rows: Int
    }

    private struct Cell: Hashable {
        let row: Int
        let column: Int
    }

    /// `columns` 列の格子に、項目を順に置く。`columns` は 1 以上であること。
    public static func place(_ items: [Item], columns: Int) -> [Placement] {
        precondition(columns >= 1, "列は 1 つ以上必要")
        var taken = Set<Cell>()
        var placements = [Placement]()
        for item in items {
            var placement: Placement?
            var row = 0
            while placement == nil {
                for column in 0..<columns {
                    let cells = (row..<row + item.rows).map { Cell(row: $0, column: column) }
                    guard cells.allSatisfy({ !taken.contains($0) }) else { continue }
                    taken.formUnion(cells)
                    placement = Placement(id: item.id, column: column, row: row, rows: item.rows)
                    break
                }
                row += 1
            }
            if let placement {
                placements.append(placement)
            }
        }
        return placements
    }

    /// そのマスを使っている項目の ID。どれも使っていなければ nil。
    public static func id(atColumn column: Int, row: Int, in placements: [Placement]) -> String? {
        placements.first { placement in
            placement.column == column && row >= placement.row && row < placement.row + placement.rows
        }?.id
    }
}
