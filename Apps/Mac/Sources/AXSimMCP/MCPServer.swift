import Foundation

/// MCP（Model Context Protocol）の stdio サーバー。1 行 1 メッセージの JSON-RPC 2.0。
/// 依存を増やさないため SDK は使わず、必要な initialize / tools/list / tools/call / ping だけを実装する。
final class MCPServer: @unchecked Sendable {
    let tools: [MCPTool]
    private let output = FileHandle.standardOutput
    private let writeLock = NSLock()

    init(tools: [MCPTool]) {
        self.tools = tools
    }

    func run() async {
        for await line in Self.lines() {
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            await handle(message)
        }
    }

    /// 標準入力を行ごとに流す。
    static func lines() -> AsyncStream<String> {
        AsyncStream { continuation in
            Thread.detachNewThread {
                while let line = readLine(strippingNewline: true) {
                    if !line.isEmpty {
                        continuation.yield(line)
                    }
                }
                continuation.finish()
            }
        }
    }

    func handle(_ message: [String: Any]) async {
        let method = message["method"] as? String ?? ""
        let id = message["id"]
        let params = message["params"] as? [String: Any] ?? [:]
        // id の無いものは通知なので返事をしない
        guard let id else { return }
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String
            respond(id: id, result: [
                "protocolVersion": requested ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "axsimulator", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"],
                "instructions": """
                Ajimi: iOS シミュレーターのアクセシビリティを調べる。まず list_simulators で起動中の udid を選び、
                get_voiceover_order で VoiceOver の読み上げ順と読み上げ文を、run_accessibility_audit で警告を得る。
                要素の操作は element_id を使う（get_voiceover_order / get_accessibility_tree が返す）。
                """
            ])
        case "ping":
            respond(id: id, result: [:])
        case "tools/list":
            respond(id: id, result: ["tools": tools.map(\.descriptor)])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard let tool = tools.first(where: { $0.name == name }) else {
                respondError(id: id, code: -32602, message: "unknown tool: \(name)")
                return
            }
            do {
                let content = try await tool.handler(arguments)
                respond(id: id, result: ["content": content.map(\.json), "isError": false])
            } catch {
                respond(id: id, result: [
                    "content": [["type": "text", "text": error.localizedDescription]],
                    "isError": true
                ])
            }
        default:
            respondError(id: id, code: -32601, message: "method not found: \(method)")
        }
    }

    func respond(id: Any, result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func respondError(id: Any, code: Int, message: String) {
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        writeLock.withLock { output.write(data) }
    }
}

struct MCPTool {
    var name: String
    var description: String
    var properties: [String: [String: Any]]
    var required: [String]
    var handler: @Sendable ([String: Any]) async throws -> [MCPContent]

    var descriptor: [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required]
        ]
    }
}

// [String: Any] は Sendable ではないが、ツールの定義は起動時に作って書き換えない
extension MCPTool: @unchecked Sendable {}

enum MCPContent {
    case text(String)
    case image(Data, mimeType: String)

    var json: [String: Any] {
        switch self {
        case let .text(text):
            ["type": "text", "text": text]
        case let .image(data, mimeType):
            ["type": "image", "data": data.base64EncodedString(), "mimeType": mimeType]
        }
    }

    static func json(_ object: Any) -> MCPContent {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return .text(String(data: data, encoding: .utf8) ?? "{}")
    }
}

enum MCPArgumentError: LocalizedError {
    case missing(String)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case let .missing(name): "引数 \(name) がありません。"
        case let .invalid(message): message
        }
    }
}

extension [String: Any] {
    func string(_ key: String) throws -> String {
        guard let value = self[key] as? String, !value.isEmpty else { throw MCPArgumentError.missing(key) }
        return value
    }

    func optionalString(_ key: String) -> String? {
        self[key] as? String
    }

    func double(_ key: String) throws -> Double {
        if let value = self[key] as? Double {
            return value
        }
        if let value = self[key] as? Int {
            return Double(value)
        }
        if let value = self[key] as? NSNumber {
            return value.doubleValue
        }
        throw MCPArgumentError.missing(key)
    }

    func bool(_ key: String) -> Bool? {
        self[key] as? Bool
    }
}
