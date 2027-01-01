import AXSimCore
import Foundation

// 引数なし: MCP サーバー（stdio）として動く。
// `axsim-mcp order [udid]` など: 手で確かめるためのコマンド。
DeveloperDirectory.activate()
let arguments = CommandLine.arguments.dropFirst()
let context = ToolContext()
let tools = Tools.all(context: context)

if let command = arguments.first {
    let names = [
        "order": "get_voiceover_order", "tree": "get_accessibility_tree", "audit": "run_accessibility_audit",
        "list": "list_simulators", "apps": "list_apps"
    ]
    guard let toolName = names[command], let tool = tools.first(where: { $0.name == toolName }) else {
        FileHandle.standardError.write(Data("usage: axsim-mcp [order|tree|audit|list|apps] [udid]\n".utf8))
        exit(2)
    }
    var toolArguments = [String: Any]()
    if arguments.count > 1 {
        toolArguments["udid"] = arguments[arguments.startIndex + 1]
    }
    let started = Date()
    do {
        for content in try await tool.handler(toolArguments) {
            if case let .text(text) = content {
                print(text)
            }
        }
        FileHandle.standardError.write(Data(String(format: "%.2fs\n", Date().timeIntervalSince(started)).utf8))
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
} else {
    await MCPServer(tools: tools).run()
}
