#if DEBUG
import AppKit
import AXSimCore
import SwiftUI

/// debug-remote の、カメラ、並べた画面、場所と経路、設定の画像の書き出し。
extension DebugRemote {
    /// カメラ、並べた画面、設定の画像の操作。扱ったら true。
    static func runCameraAndPaneCommand(_ command: String, model: AppModel) -> Bool {
        if command.hasPrefix("panel:") {
            // インスペクターの「設定」の中身だけを描いて画像にする。「panel:list:<path>」
            let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
            if parts.count == 3 {
                renderPanel(model: model, to: parts[2], pad: parts[1] == "pad", editor: parts[1].hasPrefix("editor"))
            }
        } else if command.hasPrefix("camera:") {
            // 「camera:off」「camera:sample」「camera:mac」「camera:room」「camera:video:<パス>」
            let value = String(command.dropFirst(7))
            let source: CameraFeed.Source? = switch value {
            case "off": .off
            case "sample": .sampleVideo
            case "mac": .mac
            case "room": .room
            default: value.hasPrefix("video:") ? .video(URL(fileURLWithPath: String(value.dropFirst(6)))) : nil
            }
            if let source {
                Task { await model.applyCamera(source) }
            }
        } else if command.hasPrefix("pane:") {
            runPaneCommand(command)
        } else {
            return false
        }
        return true
    }

    /// 並べた画面の操作。「pane:toggle:<udid>」（並べる・外す）、「pane:activate:<udid>」など。
    private static func runPaneCommand(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let group = paneGroup else { return }
        switch parts[1] {
        case "toggle": group.toggle(udid: parts[2])
        case "activate": group.show(udid: parts[2])
        case "sync": group.syncsInput = parts[2] == "on"
        case "syncsettings": group.syncsSettings = parts[2] == "on"
        case "move":
            // 「pane:move:<udid>:<先頭から数えた位置>」
            let args = parts[2].split(separator: ":").map(String.init)
            if args.count == 2, let index = Int(args[1]), let pane = group.panes.first(where: { $0.selectedDevice?.udid == args[0] }) {
                withAnimation(.linear(duration: 2)) { group.arrange(group.panes, moving: pane, to: index) }
            }
        default: break
        }
    }

    /// 場所、経路、ダークモードの操作。扱ったら true。
    static func runLocationCommand(_ command: String, model: AppModel) -> Bool {
        if command == "library:sample" {
            registerSampleLibrary()
        } else if command.hasPrefix("route:") {
            // 「route:play:<名前>」「route:stop」
            let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
            if parts.count >= 2, parts[1] == "stop" {
                model.stopRoute()
            } else if parts.count == 3, let route = LocationRoute.named(parts[2]) {
                model.playRoute(route)
            }
        } else if command.hasPrefix("location:") {
            // 「location:mac」「location:none」「location:<プリセットの名前>」
            let value = String(command.dropFirst(9))
            if value == "mac" {
                Task { await model.applyMacLocation() }
            } else if value == "none" {
                Task { await model.applyLocation(nil) }
            } else if let preset = SimulatedLocation.presets.first(where: { $0.title == value }) {
                Task { await model.applyLocation(preset.location) }
            }
        } else if command.hasPrefix("dark:") {
            // 設定の「ダークモード」のスイッチと同じ経路（設定の同期も通る）。「dark:on」「dark:off」
            let dark = command.dropFirst(5) == "on"
            Task { await model.syncSettings { await $0.applyAppearance(dark: dark) } }
        } else {
            return false
        }
        return true
    }

    /// 確かめ用の場所と経路を登録する。
    private static func registerSampleLibrary() {
        let library = LocationLibrary.shared
        if !library.locations.contains(where: { $0.name == "Shibuya" }) {
            _ = library.addLocation(name: "Shibuya", latitude: 35.6580, longitude: 139.7016)
        }
        if !library.routes.contains(where: { $0.name == "Timed Walk" }) {
            library.routes.append(LocationRoute(name: "Timed Walk", points: [
                RoutePoint(latitude: 35.6812, longitude: 139.7671), RoutePoint(latitude: 35.6580, longitude: 139.7016, delay: 3),
                RoutePoint(latitude: 35.6896, longitude: 139.7006, delay: 3)
            ], playback: .timed))
        }
        if !library.routes.contains(where: { $0.name == "Fast Drive" }) {
            library.routes.append(LocationRoute(name: "Fast Drive", points: [
                RoutePoint(latitude: 35.6812, longitude: 139.7671), RoutePoint(latitude: 35.6896, longitude: 139.7006)
            ], playback: .simctl, speed: 1000, updateInterval: 1))
        }
    }

    static func renderPanel(model: AppModel, to path: String, pad: Bool = false, editor: Bool = false) {
        // インスペクターの「設定」と同じ幅（400）で描く
        let content: AnyView = pad ? AnyView(VStack(spacing: 0) { SettingsListView(model: model); RoomPad(model: model) }) : AnyView(SettingsListView(model: model))
        if editor {
            let library = LocationLibrary.shared
            let showsRoutes = path.contains("routes")
            let view = LocationEditor(
                model: model, library: library, tab: showsRoutes ? .routes : .locations,
                selectedLocationID: library.locations.first?.id, selectedRouteID: library.routes.first?.id
            )
            let editorHost = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            editorHost.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
            editorHost.layoutSubtreeIfNeeded()
            if let rep = editorHost.bitmapImageRepForCachingDisplay(in: editorHost.bounds) {
                editorHost.cacheDisplay(in: editorHost.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            return
        }
        let host = NSHostingView(rootView: content.frame(height: 900).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 900)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
