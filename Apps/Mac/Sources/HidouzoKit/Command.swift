import Foundation

/// コマンドを実行し、標準出力を返す。テストで差し替える
public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String]) async throws -> Data
}

public struct Command: CommandRunning {
    public init() {}

    public func run(_ executable: String, _ arguments: [String]) async throws -> Data {
        // パイプは、読み切る前にいっぱいになると止まるので、ファイルに書かせる
        let folder = FileManager.default.temporaryDirectory.appending(path: "hidouzo-command-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (out, err) = (folder.appending(path: "out"), folder.appending(path: "err"))
        for file in [out, err] { FileManager.default.createFile(atPath: file.path, contents: nil) }

        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        guard status == 0 else {
            let detail = String(decoding: (try? Data(contentsOf: err)) ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw HidouzoError(detail.isEmpty ? "\(arguments.first ?? executable) に失敗しました（\(status)）" : String(detail.suffix(600)))
        }
        return try Data(contentsOf: out)
    }
}
