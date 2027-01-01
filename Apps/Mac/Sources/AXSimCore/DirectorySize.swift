import Foundation

/// フォルダの中のファイルが、ディスクに使っている量の合計（バイト）。
/// アプリのバンドルとデータのフォルダの大きさを測るのに使う。大きいフォルダは時間がかかるので、呼ぶ側は裏で動かす。
public enum DirectorySize {
    public static func bytes(at path: String) -> Int64 {
        let root = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: []) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
