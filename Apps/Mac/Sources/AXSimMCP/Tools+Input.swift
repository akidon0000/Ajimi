import AXSimCore
import CoreGraphics
import Foundation

/// 指とボタンの操作（dtuhidd 経由）。
extension Tools {
    static func tap(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "tap",
            description: "画面の座標（ポイント）を指でタップする。VoiceOver が入っていれば、指を置いた要素にカーソルが移る。",
            properties: ["udid": udid, "x": ["type": "number"], "y": ["type": "number"], "double": ["type": "boolean", "description": "ダブルタップにする"]],
            required: ["x", "y"]
        ) { arguments in
            let input = try context.touchInput(arguments)
            let size = try await context.screenSize(arguments)
            let point = try CGPoint(x: arguments.double("x"), y: arguments.double("y"))
            if arguments.bool("double") ?? false {
                try await input.doubleTap(TouchInput.Fingers(point), screenSize: size)
            } else {
                try await input.tap(at: point, screenSize: size)
            }
            return [.text("tapped")]
        }
    }

    static func swipe(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "swipe",
            description: "指を 1 本（two_fingers で 2 本）で、座標から座標へ動かす。スクロールやスワイプ操作に使う。",
            properties: [
                "udid": udid, "from_x": ["type": "number"], "from_y": ["type": "number"], "to_x": ["type": "number"], "to_y": ["type": "number"],
                "duration_ms": ["type": "integer", "description": "既定 300"], "two_fingers": ["type": "boolean"]
            ],
            required: ["from_x", "from_y", "to_x", "to_y"]
        ) { arguments in
            let input = try context.touchInput(arguments)
            let size = try await context.screenSize(arguments)
            let start = try CGPoint(x: arguments.double("from_x"), y: arguments.double("from_y"))
            let end = try CGPoint(x: arguments.double("to_x"), y: arguments.double("to_y"))
            let twoFingers = arguments.bool("two_fingers") ?? false
            func fingers(_ point: CGPoint) -> TouchInput.Fingers {
                twoFingers ? TouchInput.Fingers(CGPoint(x: point.x - 30, y: point.y), CGPoint(x: point.x + 30, y: point.y)) : TouchInput.Fingers(point)
            }
            let duration = Duration.milliseconds((arguments["duration_ms"] as? Int) ?? 300)
            try await input.swipe(from: fingers(start), to: fingers(end), screenSize: size, duration: duration)
            return [.text("swiped")]
        }
    }

    static func longPress(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "long_press",
            description: "座標を長押しする（コンテキストメニューなど）。",
            properties: ["udid": udid, "x": ["type": "number"], "y": ["type": "number"], "duration_ms": ["type": "integer", "description": "既定 1000"]],
            required: ["x", "y"]
        ) { arguments in
            let input = try context.touchInput(arguments)
            let size = try await context.screenSize(arguments)
            let point = try CGPoint(x: arguments.double("x"), y: arguments.double("y"))
            try await input.longPress(at: point, screenSize: size, duration: .milliseconds((arguments["duration_ms"] as? Int) ?? 1000))
            return [.text("pressed")]
        }
    }

    static func pressButton(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "press_button",
            description: "端末のボタンを押す（home、lock、volume_up、volume_down）。",
            properties: ["udid": udid, "button": ["type": "string", "enum": ["home", "lock", "volume_up", "volume_down"]]],
            required: ["button"]
        ) { arguments in
            let names: [String: HardwareButton] = ["home": .home, "lock": .lock, "volume_up": .volumeUp, "volume_down": .volumeDown]
            guard let button = try names[arguments.string("button")] else { throw MCPArgumentError.invalid("button が不正です。") }
            try await context.buttonInput(arguments).press(button)
            return [.text("pressed \(button.rawValue)")]
        }
    }

    static func typeText(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "type_text",
            description: """
            入力中のテキスト欄に、ハードウェアキーボードで文字を打つ（先に tap で欄を選ぶ）。英字・数字・空白・改行・US 配列の記号だけを打てる。
            日本語などは set_value で値を書き換える。iOS のハードウェアキーボードの配列が US でないと、記号は別の文字になる。
            """,
            properties: ["udid": udid, "text": ["type": "string"]],
            required: ["text"]
        ) { arguments in
            let text = try arguments.string("text")
            let session = try context.session(arguments)
            let snapshot = try await session.snapshotRecovering(simctl: context.simctl)
            let input = try context.keyboardInput(arguments)
            if let missing = try await input.type(text) {
                throw MCPArgumentError.invalid("「\(missing)」はキーボードで打てません。set_value で値を書き換えてください。")
            }
            input.waitUntilSent()
            let editing = snapshot.allNodes.contains { $0.traits.contains(.isEditing) }
            return [.text(editing ? "typed \(text.count) characters" : "typed \(text.count) characters（入力中のテキスト欄が見つからなかった。先に tap で欄を選ぶ）")]
        }
    }

    static func pressKey(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "press_key",
            description: "ハードウェアキーボードのキーを 1 回押す（return、delete、tab、escape、矢印など）。shift を付けると Shift を押しながら。",
            properties: [
                "udid": udid,
                "key": ["type": "string", "enum": KeyboardUsage.namedKeys.keys.sorted()],
                "shift": ["type": "boolean"]
            ],
            required: ["key"]
        ) { arguments in
            let name = try arguments.string("key")
            guard let usage = KeyboardUsage.namedKeys[name] else { throw MCPArgumentError.invalid("key が不正です。") }
            let input = try context.keyboardInput(arguments)
            try await input.pressKey(usageCode: usage, shift: arguments.bool("shift") ?? false)
            input.waitUntilSent()
            return [.text("pressed \(name)")]
        }
    }

    static func voiceOverGesture(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "voiceover_gesture",
            description: """
            シミュレーターの本物の VoiceOver に指のジェスチャーを送る（先に set_voiceover で入れておく）。
            next / previous（左右フリック）、activate（ダブルタップ）、escape（2 本指でこする）、rotor_next / rotor_previous（2 本指で回す）、
            rotor_up / rotor_down（上下フリック）、pause（2 本指タップ）、magic_tap、read_all、read_from_here。
            """,
            properties: ["udid": udid, "gesture": ["type": "string", "enum": VoiceOverGesture.allCases.map(\.mcpName)]],
            required: ["gesture"]
        ) { arguments in
            let name = try arguments.string("gesture")
            guard let gesture = VoiceOverGesture.allCases.first(where: { $0.mcpName == name }) else {
                throw MCPArgumentError.invalid("gesture が不正です。")
            }
            let size = try await context.screenSize(arguments)
            try await gesture.perform(with: context.touchInput(arguments), screenSize: size)
            return [.text("performed \(name)")]
        }
    }
}

extension VoiceOverGesture {
    /// MCP の引数の名前（rotorNext → rotor_next）。
    var mcpName: String {
        rawValue.replacingOccurrences(of: "([A-Z])", with: "_$1", options: .regularExpression).lowercased()
    }
}
