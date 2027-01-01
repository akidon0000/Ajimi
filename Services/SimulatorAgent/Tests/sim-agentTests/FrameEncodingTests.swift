import Foundation
import Testing
@testable import sim_agent

/// 読む側（Services/SessionManager/test/frames.test.ts）と同じ並びであること。ずれると、画面が映らなくなる
@Suite("Session Manager へ送る画面の形")
struct FrameEncodingTests {
    @Test("JPEG は、先頭に 0 を付ける")
    func jpeg() throws {
        let sent = try #require(AgentServer.encode(.frame(Data([0xFF, 0xD8]))))
        #expect([UInt8](sent.data) == [0, 0xFF, 0xD8])
        #expect(sent.opcode == .binary)
    }

    @Test("H.264 は、種類、キーフレームの印、ビッグエンディアンの時刻のあとに続ける", arguments: [true, false])
    func h264(isKeyframe: Bool) throws {
        let frame = H264Frame(data: Data([0, 0, 0, 1, 0x67]), isKeyframe: isKeyframe, timestampMs: 0x0102_0304_0506_0708)
        let sent = try #require(AgentServer.encode(.video(frame)))
        #expect([UInt8](sent.data) == [1, isKeyframe ? 1 : 0, 1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 1, 0x67])
    }
}
