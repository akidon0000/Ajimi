#if DEBUG
import AppKit
import AjimiKit
import AXSimCore
import SwiftUI

/// 開発用。シェルから分散通知でアプリを操作し、ウィンドウの画像を書き出す（画面収録の権限が無くても PR の画像を撮れるように）。
///
/// ```sh
/// xcrun swift Tools/debug-remote.swift snapshot /tmp/window.png
/// xcrun swift Tools/debug-remote.swift command next
/// ```
@MainActor
enum DebugRemote {
    static let name = Notification.Name("dev.akidon0000.ajimi.debug")
    private nonisolated(unsafe) static var observer: NSObjectProtocol?
    static var inspectorTab: ((String) -> Void)?
    static var openWindow: ((String) -> Void)?
    weak static var pullRequests: PullRequestModel?
    /// 窓の画面の組（複数並べる確認用）。
    weak static var paneGroup: PaneGroup?

    static func install(model: AppModel) {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { notification in
            let info = notification.userInfo as? [String: String] ?? [:]
            MainActor.assumeIsolated {
                // 窓が複数あるときは、いちばん前の窓の端末を操作する
                let frontTitle = NSApp.orderedWindows.first { $0.isVisible }?.title
                let target = AppModel.all.first { $0.selectedDevice?.name == frontTitle } ?? AppModel.all.first ?? model
                handle(info, model: target)
            }
        }
    }

    private static func handle(_ info: [String: String], model: AppModel) {
        switch info["action"] {
        case "snapshot":
            if let path = info["path"] {
                snapshot(to: path)
            }
        case "capture":
            // 画面に出ているままの窓の画像。自分の窓なので、画面収録の許可は要らない
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let path = info["value"], let window = NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                  let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 4)?.takeRetainedValue() else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        case "command":
            run(info["value"] ?? "", model: model)
        case "tab":
            inspectorTab?(info["value"] ?? "")
        default:
            break
        }
    }

    private static func run(_ command: String, model: AppModel) {
        let simple: [String: (AppModel) -> Void] = [
            "next": { $0.moveNext() },
            "previous": { $0.movePrevious() },
            "first": { $0.moveFirst() },
            "activate": { $0.activateFocused() },
            "escape": { $0.escape() },
            "path": { $0.settings.showPath.toggle() },
            "refresh": { model in Task { await model.refresh() } },
            "reconnect": { model in Task { await model.reconnectAccessibility() } },
            // ツリーが続けて取れないときの帯を出す（PR の証跡を撮るため）
            "banner:tree": { model in
                model.errorMessage = SimulatorError.noFrontmostApplication.localizedDescription
                model.isTreeUnavailable = true
            },
            "audit": { model in Task { await model.runAudit(deep: true) } },
            "dynamic": { model in Task { await model.checkDynamicType(size: .accessibilityExtraLarge) } },
            "voiceover:on": { model in Task { await model.setSimulatorVoiceOver(true) } },
            "voiceover:off": { model in Task { await model.setSimulatorVoiceOver(false) } },
            "home": { $0.press(.home) },
            "screenshot": { model in Task { await model.takeScreenshot() } },
            "record": { model in Task { await model.toggleRecording() } },
            "storage": { model in Task { await model.loadStorage() } },
            "textsize:up": { model in Task { await model.stepContentSize(by: 1) } },
            "textsize:down": { model in Task { await model.stepContentSize(by: -1) } }
        ]
        if let action = simple[command] {
            action(model)
        } else if !runWindowCommand(command, model: model), !runInputCommand(command, model: model) {
            runWithArgument(command, model: model)
        }
    }

    /// 「名前:値」の形の操作。
    private static func runWithArgument(_ command: String, model: AppModel) {
        if command.hasPrefix("focus:"), let index = Int(command.dropFirst(6)), index < model.stops.count {
            model.focusedID = model.stops[index].id
        } else if command.hasPrefix("gesture:"), let gesture = VoiceOverGesture(rawValue: String(command.dropFirst(8))) {
            model.perform(gesture)
        } else if command.hasPrefix("setting:"), let setting = AccessibilitySetting(rawValue: String(command.dropFirst(8))) {
            Task { await model.toggle(setting) }
        } else if command.hasPrefix("hinge:"), let degrees = Double(command.dropFirst(6)) {
            (paneGroup?.active ?? model).setHinge(degrees)
        } else if command.hasPrefix("pr:"), let number = Int(command.dropFirst(3)) {
            // 「pr:<番号>」。一覧の PR を選ぶ
            Task {
                await pullRequests?.repositories.refresh()
                pullRequests?.repositories.pullRequests.values.joined().first { $0.number == number }.map { pullRequests?.select($0) }
            }
        } else if command.hasPrefix("setup:") {
            // 「setup:xcode」など。入っていない Mac での案内を見る
            let needs: [String: SetupNeed] = ["xcode": .xcode, "open": .openXcode("xcrun: error"), "ios": .iOS, "device": .device(type: "", runtime: "")]
            pullRequests?.setup.need = needs[String(command.dropFirst(6))]
        } else if command.hasPrefix("swing:"), let degrees = Double(command.dropFirst(6)) {
            (paneGroup?.active ?? model).swingHinge(to: degrees)
        } else if command.hasPrefix("volume:"), let level = Int(command.dropFirst(7)) {
            model.setVolume(to: level)
        } else if runCameraAndPaneCommand(command, model: model) {
            return
        } else if runLocationCommand(command, model: model) {
            return
        } else if command == "appearance" {
            Task { await model.toggleAppearance() }
        } else if command.hasPrefix("textsize:"), let size = ContentSizeCategory(rawValue: String(command.dropFirst(9))) {
            Task { await model.applyContentSize(size) }
        }
    }

    /// 窓と端末の操作。扱ったら true。
    private static func runWindowCommand(_ command: String, model: AppModel) -> Bool {
        if command.hasPrefix("front:") {
            // 題名に含む文字で窓を選んで前に出す（複数窓のスナップショット用）
            let title = String(command.dropFirst(6))
            NSApp.windows.first { $0.isVisible && $0.title.contains(title) }?.orderFrontRegardless()
        } else if command.hasPrefix("close:") {
            let title = String(command.dropFirst(6))
            NSApp.windows.first { $0.isVisible && $0.title.contains(title) }?.performClose(nil)
        } else if command.hasPrefix("window:") {
            openWindow?(String(command.dropFirst(7)))
        } else if command.hasPrefix("mouse:") {
            // 「mouse:down:<x>:<y>」「mouse:drag:…」「mouse:up:…」「mouse:move:…」。窓の左上からの位置。Mac のカーソルは動かさない
            let parts = command.split(separator: ":").map(String.init)
            let types: [String: NSEvent.EventType] = ["down": .leftMouseDown, "drag": .leftMouseDragged, "up": .leftMouseUp, "move": .mouseMoved]
            guard parts.count == 4, let type = types[parts[1]], let x = Double(parts[2]), let y = Double(parts[3]),
                  let window = NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let event = NSEvent.mouseEvent(
                      with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                  ) else { return true }
            // 前面でない窓は、最初のクリックを受け取らない
            window.makeKey()
            window.sendEvent(event)
        } else if command.hasPrefix("select:") {
            model.select(udid: String(command.dropFirst(7)))
        } else {
            return false
        }
        return true
    }

    static func snapshot(to path: String) {
        // 窓が何枚あり、それぞれ何の端末を出しているかも書き出す
        let titles = NSApp.windows.filter(\.isVisible).map { "\($0.title)\t\($0.subtitle)" }
        try? titles.joined(separator: "\n").write(toFile: path + ".windows.txt", atomically: true, encoding: .utf8)
        guard let window = NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView else { return }
        SurfaceNSView.isSnapshotting = true
        defer { SurfaceNSView.isSnapshotting = false }
        view.layoutSubtreeIfNeeded()
        write(view, to: path)
        // ガラスの面（インスペクターなど）は cacheDisplay で写らないので、中の SwiftUI のビューを別の画像にする
        let base = (path as NSString).deletingPathExtension
        for (index, hosting) in hostingViews(in: view).enumerated() {
            write(hosting, to: "\(base)-\(index).png")
        }
    }

    private static func write(_ view: NSView, to path: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func hostingViews(in view: NSView) -> [NSView] {
        var result = [NSView]()
        for subview in view.subviews {
            let name = String(describing: type(of: subview))
            if name.contains("HostingView"), subview.bounds.width > 250, subview.bounds.height > 250 {
                result.append(subview)
            }
            result += hostingViews(in: subview)
        }
        return result
    }
}

@MainActor
extension LocationRoute {
    static func named(_ name: String) -> LocationRoute? {
        LocationLibrary.shared.routes.first { $0.name == name }
    }
}
#endif
