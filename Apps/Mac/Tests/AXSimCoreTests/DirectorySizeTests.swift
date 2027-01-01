@testable import AXSimCore
import Foundation
import Testing

struct DirectorySizeTests {
    @Test("フォルダの中のファイルの大きさを足し合わせる")
    func sumsFilesRecursively() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(count: 10_000).write(to: root.appendingPathComponent("a.bin"))
        try Data(count: 20_000).write(to: nested.appendingPathComponent("b.bin"))
        // ディスクの割り当ては区切りで丸められるので、下限だけを確かめる
        #expect(DirectorySize.bytes(at: root.path) >= 30_000)
    }

    @Test("無いフォルダは 0")
    func missingFolderIsZero() {
        #expect(DirectorySize.bytes(at: "/no/such/folder/for/test") == 0)
    }
}
