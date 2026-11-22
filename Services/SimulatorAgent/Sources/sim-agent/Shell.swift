import Foundation

struct ShellError: Error, CustomStringConvertible {
    var description: String
}

/// コマンドを動かして標準出力を返す。失敗したら標準エラーを添えて投げる。呼び出しは呼んだスレッドを止める。
/// `input` は標準入力に流す。ロケールは UTF-8 に固定する。Session Manager から起動されると LANG が無く、
/// `simctl` が日本語の入出力を扱えない（`simctl pbcopy` が失敗する）。
@discardableResult
func shell(_ executable: String, _ arguments: [String], input: Data? = nil) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["LANG"] = "en_US.UTF-8"
    environment["LC_ALL"] = "en_US.UTF-8"
    process.environment = environment
    let output = Pipe()
    let errors = Pipe()
    let stdin = input.map { _ in Pipe() }
    process.standardOutput = output
    process.standardError = errors
    if let stdin { process.standardInput = stdin }
    var outData = Data()
    var errData = Data()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        outData = output.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    group.enter()
    DispatchQueue.global().async {
        errData = errors.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    try process.run()
    if let stdin, let input {
        stdin.fileHandleForWriting.write(input)
        try? stdin.fileHandleForWriting.close()
    }
    process.waitUntilExit()
    group.wait()
    guard process.terminationStatus == 0 else {
        let message = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        throw ShellError(description: "\(arguments.joined(separator: " ")) が失敗した: \(message)")
    }
    return outData
}

@discardableResult
func simctl(_ arguments: [String], input: Data? = nil) throws -> Data {
    try shell("/usr/bin/xcrun", ["simctl"] + arguments, input: input)
}

func developerDir() throws -> String {
    if let path = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !path.isEmpty {
        return path
    }
    let data = try shell("/usr/bin/xcode-select", ["-p"])
    let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !path.isEmpty else { throw ShellError(description: "xcode-select -p が空") }
    return path
}
