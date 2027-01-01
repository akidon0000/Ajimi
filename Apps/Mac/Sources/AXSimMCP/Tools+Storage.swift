import AXSimCore
import CoreGraphics
import Foundation

extension Tools {
    // MARK: - 保存データ

    static func userDefaults(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "read_user_defaults",
            description: "アプリの UserDefaults（App Group を含む）を読む。アプリ本体は cfprefsd から今の値を読む。",
            properties: ["udid": udid, "bundle_id": ["type": "string"]],
            required: ["bundle_id"]
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let app = try await context.app(udid: udid, bundleID: arguments.string("bundle_id"))
            let domains = await UserDefaultsReader.read(udid: udid, app: app, simctl: context.simctl)
            return [.json(domains.map { ["domain": $0.name, "source": $0.source.rawValue, "values": $0.values.mapValues(\.jsonObject)] })]
        }
    }

    static func keychain(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "read_keychain",
            description: "アプリの Keychain の項目を読む。先に launch_app を with_agent: true で呼んでおく必要がある。",
            properties: ["udid": udid, "bundle_id": ["type": "string"]],
            required: ["bundle_id"]
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let app = try await context.app(udid: udid, bundleID: arguments.string("bundle_id"))
            let items = try await KeychainReader.read(udid: udid, app: app, simctl: context.simctl)
            return [.json(items.map { item in
                var json: [String: Any] = ["class": item.itemClassName, "title": item.title, "attributes": item.attributes.mapValues(\.jsonObject)]
                if let data = item.data {
                    json["data"] = data.jsonObject
                }
                if let status = item.status {
                    json["status"] = status
                }
                return json
            })]
        }
    }

    static func displaySettings(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "set_display_settings",
            description: "Dynamic Type の大きさ、ダークモード、コントラストを上げる、を切り替える。",
            properties: [
                "udid": udid,
                "content_size": ["type": "string", "enum": ContentSizeCategory.allCases.map(\.rawValue)],
                "appearance": ["type": "string", "enum": ["light", "dark"]],
                "increase_contrast": ["type": "boolean"]
            ],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            if let size = arguments.optionalString("content_size").flatMap(ContentSizeCategory.init(rawValue:)) {
                try await context.simctl.setContentSize(udid: udid, size)
            }
            if let appearance = arguments.optionalString("appearance") {
                try await context.simctl.setAppearance(udid: udid, dark: appearance == "dark")
            }
            if let contrast = arguments.bool("increase_contrast") {
                try await context.simctl.setIncreaseContrast(udid: udid, enabled: contrast)
            }
            return [.text("ok")]
        }
    }

    static func databases(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "read_databases",
            description: "アプリのデータコンテナにある SwiftData、Core Data、SQLite のデータベースを読む（テーブルごとに先頭 50 行）。Realm は launch_app を with_agent: true で起動してから読む。",
            properties: ["udid": udid, "bundle_id": ["type": "string"], "row_limit": ["type": "integer"]],
            required: ["bundle_id"]
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let app = try await context.app(udid: udid, bundleID: arguments.string("bundle_id"))
            guard let container = app.dataContainer else { throw MCPArgumentError.invalid("データコンテナがありません。") }
            let limit = (arguments["row_limit"] as? Int) ?? 50
            var result = [[String: Any]]()
            for file in DatabaseReader.files(in: container) {
                var entry: [String: Any] = ["path": file.relativePath, "kind": file.kind.rawValue, "bytes": file.size]
                if file.kind == .realm {
                    if let realm = try? await AgentDump.request(udid: udid, app: app, simctl: context.simctl, timeout: .seconds(2)).realm {
                        entry["classes"] = realm.classes.map { ["name": $0.name, "count": $0.count, "rows": $0.rows.prefix(limit).map(\.jsonObject)] }
                    } else {
                        entry["note"] = "Realm は、Inject して起動したアプリから読む"
                    }
                } else {
                    let tables = try DatabaseReader.tables(of: file, rowLimit: limit)
                    entry["tables"] = tables.map { table in
                        ["name": table.name, "table": table.tableName, "count": table.rowCount, "columns": table.columns, "rows": table.rows]
                    }
                }
                result.append(entry)
            }
            return [.json(result)]
        }
    }

    static func screenInfo(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "get_screen_info",
            description: "最前面のアプリ（バンドル ID）と、エージェント付きで起動していれば今の画面の UIViewController の並びを返す。",
            properties: ["udid": udid],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            let snapshot = try await context.session(arguments).snapshotRecovering(simctl: context.simctl)
            var info: [String: Any] = ["app_name": snapshot.root.label ?? ""]
            if let pid = snapshot.applicationPID, let bundleID = try await context.simctl.runningApplications(udid: udid)[pid] {
                info["bundle_id"] = bundleID
                if let app = try? await context.app(udid: udid, bundleID: bundleID),
                   let dump = try? await AgentDump.request(udid: udid, app: app, simctl: context.simctl, timeout: .seconds(1)) {
                    info["view_controllers"] = dump.viewControllers.map { ["class": $0.readableClassName, "title": $0.title] }
                }
            }
            return [.json(info)]
        }
    }

    static func voiceOver(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "set_voiceover",
            description: "シミュレーターの中の本物の VoiceOver を入れる・切る。enabled を省くと今の状態だけを返す。入れているあいだ、get_voiceover_order の voiceover_focused が本物の VoiceOver のカーソルを示す。",
            properties: ["udid": udid, "enabled": ["type": "boolean"]],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            if let enabled = arguments.bool("enabled") {
                try await context.simctl.setVoiceOverEnabled(udid: udid, enabled)
            }
            let state = try await context.simctl.isVoiceOverEnabled(udid: udid)
            return [.json(["voiceover_enabled": state])]
        }
    }

    static func accessibilitySettings(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "set_accessibility_setting",
            description: "シミュレーターの「設定 > アクセシビリティ」を切り替える（太字、ボタンの形、オン/オフラベル、コントラストを上げる、透明度を下げる、視差効果を減らす、反転、グレイスケール、カラー以外で区別、ホワイトポイントを下げる、VoiceOver）。動いているアプリにすぐ反映される。setting を省くと、すべての今の値と外観（ダークか）を返す。",
            properties: [
                "udid": udid,
                "setting": ["type": "string", "enum": AccessibilitySetting.allCases.map(\.rawValue)],
                "enabled": ["type": "boolean"]
            ],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            if let name = arguments.optionalString("setting") {
                guard let setting = AccessibilitySetting(rawValue: name) else {
                    throw MCPArgumentError.invalid("setting は \(AccessibilitySetting.allCases.map(\.rawValue).joined(separator: ", ")) のどれかです。")
                }
                guard let enabled = arguments.bool("enabled") else {
                    throw MCPArgumentError.missing("enabled")
                }
                try await context.simctl.setAccessibility(setting, enabled: enabled, udid: udid)
            }
            let states = try await context.simctl.accessibilitySettings(udid: udid)
            var result = [String: Any]()
            for (setting, value) in states {
                result[setting.rawValue] = value
            }
            result["dark_appearance"] = await (try? context.simctl.isDarkAppearance(udid: udid)) ?? false
            if let size = try? await context.simctl.contentSize(udid: udid) {
                result["content_size"] = size.rawValue
            }
            return [.json(result)]
        }
    }

    static func showInApp(_ context: ToolContext) -> MCPTool {
        MCPTool(
            name: "show_in_app",
            description: "Ajimi.app でその端末を開き、要素を選んだ状態にする（アプリが起動している必要がある）。",
            properties: ["udid": udid, "element_id": elementID],
            required: []
        ) { arguments in
            let udid = try context.resolveUDID(arguments)
            AppLink.post(udid: udid, elementID: arguments.optionalString("element_id"))
            return [.text("sent")]
        }
    }
}
