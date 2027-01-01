import Foundation
import SQLite3

/// アプリのデータコンテナにあるデータベース（SwiftData、Core Data、SQLite、Realm）を探して読む。
public enum DatabaseReader {
    public enum Kind: String, Sendable {
        /// SwiftData または Core Data（SQLite に Z_PRIMARYKEY がある）
        case coreData
        case sqlite
        /// Realm は形式が独自なので、エージェント付きで起動したアプリから読む
        case realm
    }

    public struct File: Sendable, Hashable, Identifiable {
        public var path: String
        public var relativePath: String
        public var kind: Kind
        public var size: Int64

        public var id: String {
            path
        }
    }

    public struct Table: Sendable, Identifiable {
        /// Core Data の実体の名前（ZITEM → Item）。SQLite ならテーブルの名前。
        public var name: String
        public var tableName: String
        public var rowCount: Int
        public var columns: [String]
        public var rows: [[String]]

        public var id: String {
            tableName
        }
    }

    private static let sqliteExtensions: Set = ["sqlite", "sqlite3", "db", "store"]
    /// Core Data の履歴の記録（persistent history）。アプリのデータではないので出さない。
    static let coreDataInternalTables: Set = ["ACHANGE", "ATRANSACTION", "ATRANSACTIONSTRING"]

    /// データコンテナの中のデータベースを探す（Caches と tmp は除く）。
    public static func files(in container: String) -> [File] {
        let root = URL(fileURLWithPath: container)
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files = [File]()
        for case let url as URL in enumerator {
            let relative = String(url.path.dropFirst(root.path.count + 1))
            if relative.hasPrefix("tmp/") || relative.hasPrefix("Library/Caches/") {
                enumerator.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if ext == "realm" {
                files.append(File(path: url.path, relativePath: relative, kind: .realm, size: size))
            } else if sqliteExtensions.contains(ext), isSQLite(url) {
                let kind: Kind = hasTable("Z_PRIMARYKEY", at: url.path) ? .coreData : .sqlite
                files.append(File(path: url.path, relativePath: relative, kind: kind, size: size))
            }
        }
        return files.sorted { $0.relativePath < $1.relativePath }
    }

    static func isSQLite(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 16)) ?? Data()
        return header.starts(with: Data("SQLite format 3".utf8))
    }

    /// テーブルの一覧と、各テーブルの先頭の行を読む。
    /// 動いているアプリの書き込みを邪魔しないよう、-wal と -shm と一緒に一時的な場所へ写してから開く。
    public static func tables(of file: File, rowLimit: Int = 100) throws -> [Table] {
        let copy = try snapshotCopy(of: file.path)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        var database: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            throw DatabaseError.cannotOpen(file.relativePath)
        }
        defer { sqlite3_close(database) }
        let entityNames = file.kind == .coreData ? coreDataEntityNames(database) : [:]
        let names = query(database, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name").rows.compactMap(\.first)
        return names.filter { file.kind != .coreData || !(Self.coreDataInternalTables.contains($0) || $0.hasPrefix("Z_")) }.map { name in
            let quoted = name.replacingOccurrences(of: "\"", with: "\"\"")
            let count = Int(query(database, "SELECT COUNT(*) FROM \"\(quoted)\"").rows.first?.first ?? "0") ?? 0
            let result = query(database, "SELECT * FROM \"\(quoted)\" LIMIT \(rowLimit)")
            return Table(name: entityNames[name] ?? name, tableName: name, rowCount: count, columns: result.columns, rows: result.rows)
        }
    }

    /// Core Data のテーブル名（ZITEM）と実体の名前（Item）の対応。
    static func coreDataEntityNames(_ database: OpaquePointer) -> [String: String] {
        var result = [String: String]()
        for row in query(database, "SELECT Z_NAME FROM Z_PRIMARYKEY").rows {
            if let name = row.first {
                result["Z" + name.uppercased()] = name
            }
        }
        return result
    }

    static func hasTable(_ name: String, at path: String) -> Bool {
        guard let copy = try? snapshotCopy(of: path) else { return false }
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        var database: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else { return false }
        defer { sqlite3_close(database) }
        return !query(database, "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '\(name)'").rows.isEmpty
    }

    static func snapshotCopy(of path: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("axsim-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: path)
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: destination)
        for suffix in ["-wal", "-shm"] {
            let companion = URL(fileURLWithPath: path + suffix)
            if FileManager.default.fileExists(atPath: companion.path) {
                try? FileManager.default.copyItem(at: companion, to: URL(fileURLWithPath: destination.path + suffix))
            }
        }
        return destination
    }

    static func query(_ database: OpaquePointer, _ sql: String) -> (columns: [String], rows: [[String]]) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return ([], []) }
        defer { sqlite3_finalize(statement) }
        let columnCount = sqlite3_column_count(statement)
        let columns = (0..<columnCount).map { String(cString: sqlite3_column_name(statement, $0)) }
        var rows = [[String]]()
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<columnCount).map { describe(statement, column: $0) })
        }
        return (columns, rows)
    }

    static func describe(_ statement: OpaquePointer, column: Int32) -> String {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_NULL:
            return "NULL"
        case SQLITE_INTEGER:
            return String(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT:
            return String(sqlite3_column_double(statement, column))
        case SQLITE_BLOB:
            let length = Int(sqlite3_column_bytes(statement, column))
            return "<\(length) bytes>"
        default:
            guard let text = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: text)
        }
    }
}

public enum DatabaseError: LocalizedError, Sendable {
    case cannotOpen(String)

    public var errorDescription: String? {
        switch self {
        case let .cannotOpen(path): "\(path) を開けません。"
        }
    }
}
