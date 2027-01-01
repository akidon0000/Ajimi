@testable import AXSimCore
import Foundation
import Testing

struct ProcessRunnerTests {
    @Test("標準入力に渡したものを読ませる")
    func passesInput() async throws {
        let input = Data("こんにちは\n".utf8)
        let output = try await Simctl.execute(executable: "/bin/cat", arguments: [], input: input)
        #expect(output == input)
    }

    @Test("環境変数を足して動かす")
    func passesEnvironment() async throws {
        let output = try await Simctl.execute(executable: "/usr/bin/env", arguments: [], environment: ["AXSIM_TEST": "1"])
        #expect(String(bytes: output, encoding: .utf8)?.contains("AXSIM_TEST=1") == true)
    }

    @Test("失敗したら標準エラーを添えて投げる")
    func reportsStandardError() async {
        do {
            _ = try await Simctl.execute(executable: "/bin/sh", arguments: ["-c", "echo oops >&2; exit 3"], input: Data())
            Issue.record("失敗しなかった")
        } catch let SimulatorError.commandFailed(command, output) {
            #expect(command.hasPrefix("/bin/sh"))
            #expect(output == "oops")
        } catch {
            Issue.record("違うエラー: \(error)")
        }
    }

    @Test("読んでいる途中で終わっても、出力を取りこぼさない")
    func keepsOutputWrittenJustBeforeExit() async {
        let lost = await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 400 {
                group.addTask { (try? await Simctl.execute(executable: "/bin/echo", arguments: ["ok"])) != Data("ok\n".utf8) }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(lost == 0)
    }

    @Test("出力が大きくても詰まらない")
    func readsLargeOutput() async throws {
        let output = try await Simctl.execute(executable: "/bin/sh", arguments: ["-c", "head -c 2000000 /dev/zero"])
        #expect(output.count == 2_000_000)
    }

    @Test("起動できないコマンドはそのエラーを投げる")
    func throwsWhenLaunchFails() async {
        await #expect(throws: (any Error).self) {
            _ = try await Simctl.execute(executable: "/nonexistent/axsim", arguments: [])
        }
    }
}
