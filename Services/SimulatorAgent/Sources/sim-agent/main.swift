import Foundation

var port: UInt16 = 9100
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    if argument == "--port", let value = arguments.popFirst(), let number = UInt16(value) {
        port = number
    } else if argument == "--help" || argument == "-h" {
        print("使い方: sim-agent [--port 9100]\n127.0.0.1 の WebSocket で、iOS Simulator の画面を流し、操作を受ける。")
        exit(0)
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
do {
    let server = try AgentServer(port: port)
    server.start()
    withExtendedLifetime(server) { RunLoop.main.run() }
} catch {
    FileHandle.standardError.write(Data("起動に失敗: \(error)\n".utf8))
    exit(1)
}
