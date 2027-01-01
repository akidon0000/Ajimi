import AXSimCore
import CoreGraphics
import Foundation

extension Tools {
    // MARK: - アクセシビリティ

    static func voiceOverOrder(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "get_voiceover_order",
            description: "VoiceOver が左右スワイプで止まる順に、要素と読み上げ文（字幕）を返す。index 0 が最初の要素。",
            properties: ["udid": udid, "language": language],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            let snapshot = try await session.snapshotRecovering(simctl: context.simctl)
            let order = VoiceOverOrder(snapshot: snapshot)
            let lang = language(arguments)
            let stops = order.stops.enumerated().map { index, node in
                var item = NodeJSON.compact(node)
                let utterance = SpeechComposer.utterance(for: node, language: lang)
                item["index"] = index
                if snapshot.isAssistiveFocused(node) {
                    item["voiceover_focused"] = true
                }
                item["speech"] = utterance.mainText
                if let hint = utterance.hintText {
                    item["speech_hint"] = hint
                }
                return item
            }
            return [.json([
                "app": snapshot.root.label ?? "",
                "screen_size": [snapshot.screenSize.width, snapshot.screenSize.height],
                "stops": stops,
                "unreachable": order.unreachable.map(NodeJSON.compact),
                "voiceover_focus_id": snapshot.assistiveFocusID as Any? ?? NSNull()
            ])]
        }
    }

    static func accessibilityTree(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "get_accessibility_tree",
            description: "最前面のアプリのアクセシビリティツリー（入れ子の JSON）。",
            properties: ["udid": udid, "max_depth": ["type": "integer", "description": "辿る深さ（既定 60）"]],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            let depth = (arguments["max_depth"] as? Int) ?? 60
            let snapshot = try await session.snapshotRecovering(maxDepth: depth, simctl: context.simctl)
            return [.json(NodeJSON.tree(snapshot.root))]
        }
    }

    static func audit(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "run_accessibility_audit",
            description: "画面のアクセシビリティを監査する（説明なし、ヒット領域、コントラスト、ラベルの重複、ナビゲーション順など）。",
            properties: [
                "udid": udid, "language": language,
                "contrast": ["type": "boolean", "description": "画面の画素からコントラストを測る（既定 true）"],
                "hit_test": ["type": "boolean", "description": "要素の中心をヒットテストする（既定 true、要素が多いと遅い）"]
            ],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            let snapshot = try await session.snapshotRecovering(simctl: context.simctl)
            let image = (arguments.bool("contrast") ?? true) ? try? session.screenshot(pointSize: snapshot.screenSize) : nil
            let hits = (arguments.bool("hit_test") ?? true) ? session.hitTest(stops: VoiceOverOrder(snapshot: snapshot).stops) : nil
            let issues = AuditEngine.run(AuditInput(snapshot: snapshot, screenImage: image, hitTestResults: hits, language: language(arguments)))
            return [.json(issues.map { NodeJSON.issue($0, snapshot: snapshot) })]
        }
    }

    static func dynamicType(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "check_dynamic_type",
            description: "文字サイズを大きくして（既定は AX3）ツリーを取り直し、大きくならない文字、画面からはみ出す文字、重なる文字を探す。終わったら文字サイズを元に戻す。",
            properties: [
                "udid": udid, "language": language,
                "content_size": ["type": "string", "enum": ContentSizeCategory.allCases.map(\.rawValue), "description": "比べる文字サイズ（既定 accessibility-extra-large）"]
            ],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            let size = arguments.optionalString("content_size").flatMap(ContentSizeCategory.init(rawValue:)) ?? .accessibilityExtraLarge
            let issues = try await DynamicTypeCheck.run(session: session, size: size, simctl: context.simctl, language: language(arguments))
            let snapshot = try await session.snapshotRecovering(simctl: context.simctl)
            return [.json(issues.map { NodeJSON.issue($0, snapshot: snapshot) })]
        }
    }

    static func describePoint(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "describe_point",
            description: "座標（ポイント）にある要素と、その読み上げ文を返す。VoiceOver で指を置いたときと同じ。",
            properties: ["udid": udid, "x": ["type": "number"], "y": ["type": "number"], "language": language],
            required: ["x", "y"]
        ) { arguments in
            let session = try context.session(arguments)
            let node = try session.element(at: CGPoint(x: arguments.double("x"), y: arguments.double("y")))
            var item = NodeJSON.compact(node)
            item["speech"] = SpeechComposer.utterance(for: node, language: language(arguments)).fullText
            return [.json(item)]
        }
    }

    static func activate(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "activate_element",
            description: "要素を実行する（VoiceOver のダブルタップ）。element_id か x, y のどちらかを渡す。",
            properties: ["udid": udid, "element_id": elementID, "x": ["type": "number"], "y": ["type": "number"]],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            if let elementID = arguments.optionalString("element_id") {
                try session.perform(.press, on: elementID)
                return [.text("activated \(elementID)")]
            }
            let node = try session.activate(at: CGPoint(x: arguments.double("x"), y: arguments.double("y")))
            return [.text("activated \(node.displayName)")]
        }
    }

    static func performAction(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "perform_action",
            description: "要素にアクションを送る。escape は戻る（2 本指でこする）、scroll_* は 3 本指スワイプ、increment / decrement は調整可能な要素の上下スワイプ。",
            properties: [
                "udid": udid, "element_id": elementID,
                "action": ["type": "string", "enum": ["press", "escape", "increment", "decrement", "scroll_down", "scroll_up", "scroll_left", "scroll_right", "scroll_to_visible", "show_menu"]]
            ],
            required: ["element_id", "action"]
        ) { arguments in
            let session = try context.session(arguments)
            let names: [String: ElementAction] = [
                "press": .press, "escape": .escape, "increment": .increment, "decrement": .decrement,
                "scroll_down": .scrollDown, "scroll_up": .scrollUp, "scroll_left": .scrollLeft, "scroll_right": .scrollRight,
                "scroll_to_visible": .scrollToVisible, "show_menu": .showMenu
            ]
            guard let action = try names[arguments.string("action")] else { throw MCPArgumentError.invalid("action が不正です。") }
            try session.perform(action, on: arguments.string("element_id"))
            return [.text("ok")]
        }
    }

    static func setValue(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "set_value",
            description: "テキスト欄などの値を書き換える。",
            properties: ["udid": udid, "element_id": elementID, "value": ["type": "string"]],
            required: ["element_id", "value"]
        ) { arguments in
            let session = try context.session(arguments)
            try session.setValue(arguments.string("value"), on: arguments.string("element_id"))
            return [.text("ok")]
        }
    }

    static func screenshot(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "screenshot",
            description: "画面の画像（PNG）。overlay を true にすると、VoiceOver の順番の番号と枠を重ねる。",
            properties: ["udid": udid, "overlay": ["type": "boolean"], "max_width": ["type": "integer", "description": "縮小後の幅（既定 600）"]],
            required: []
        ) { arguments in
            let session = try context.session(arguments)
            // 画面が複数ある端末では、ツリーと同じ画面を撮る
            let snapshot = try? await session.snapshotRecovering(simctl: context.simctl)
            var image = try session.screenshot(pointSize: snapshot?.screenSize ?? .zero)
            if arguments.bool("overlay") ?? false, let snapshot {
                image = OverlayRenderer.render(image: image, snapshot: snapshot, stops: VoiceOverOrder(snapshot: snapshot).stops) ?? image
            }
            let width = (arguments["max_width"] as? Int) ?? 600
            guard let png = PNGEncoder.encode(image, maxWidth: width) else { throw MCPArgumentError.invalid("PNG にできませんでした。") }
            return [.image(png, mimeType: "image/png")]
        }
    }
}
