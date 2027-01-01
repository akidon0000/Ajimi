#if DEBUG
import AppKit
import AVFoundation
import AXSimCore

/// debug-remote の、指とキーの操作と状態の書き出し。利用者の操作と同じ経路（画面のビュー）を通す。
extension DebugRemote {
    /// 指とキーの操作、状態の書き出し。扱ったら true。
    static func runInputCommand(_ command: String, model: AppModel) -> Bool {
        if command.hasPrefix("tap:") {
            let numbers = command.dropFirst(4).split(separator: ",").compactMap { Double($0) }
            if numbers.count == 2 {
                let point = CGPoint(x: numbers[0], y: numbers[1])
                model.touchDown(at: point)
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    model.touchUp(at: point)
                }
            }
        } else if command.hasPrefix("scroll:") {
            // scroll:x,y,dx,dy（端末のポイント）。トラックパッドの 2 本指スクロールと同じ道筋で、指を dx,dy だけなぞる
            let numbers = command.dropFirst(7).split(separator: ",").compactMap { Double($0) }
            if numbers.count == 4 {
                scroll(from: CGPoint(x: numbers[0], y: numbers[1]), by: CGSize(width: numbers[2], height: numbers[3]))
            }
        } else if command.hasPrefix("state:") {
            // state:/path/to/state.json に、確かめたいモデルの状態を書き出す
            writeState(of: model, to: String(command.dropFirst(6)))
        } else if command.hasPrefix("type:") {
            // type:+00,0B,08 で「Abc」。Mac のキーコードを 16 進で並べ、+ を付けたキーは Shift を押しながら打つ
            typeKeys(String(command.dropFirst(5)))
        } else {
            return false
        }
        return true
    }

    static func writeState(of model: AppModel, to path: String) {
        let editing = model.snapshot?.allNodes.filter { $0.traits.contains(.isEditing) }.map(\.id) ?? []
        let state: [String: Any] = [
            "forwardsKeyboard": model.forwardsKeyboard,
            "editingElementIDs": editing,
            "focusedTraits": model.focusedNode?.traits.names ?? [],
            "stopCount": model.stops.count,
            "pressedKeys": model.keyboard.pressedKeys.sorted(),
            "waitingKeyCount": model.keyboard.waitingKeys.count,
            "touchRefreshPending": model.keyboard.touchRefreshTask != nil,
            "isReplaying": model.keyboard.isReplaying,
            "cameraSource": model.camera.source.stored,
            "macCameraRunning": model.camera.isMacCameraRunning,
            "cameraAuthorization": AVCaptureDevice.authorizationStatus(for: .video).rawValue,
            "cameraUseAge": CameraUseFile.age() ?? NSNull(),
            "errorMessage": model.errorMessage ?? NSNull()
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    /// 前面の窓の画面のビューに、キーの押す・離すを、利用者が打つのと同じ NSEvent で渡す。
    static func typeKeys(_ codes: String) {
        guard let surface = frontSurfaceView(), let window = surface.window else { return }
        func event(_ type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: keyCode
            )
        }
        Task { @MainActor in
            for code in codes.split(separator: ",") {
                let shifted = code.hasPrefix("+")
                guard let keyCode = UInt16(code.drop { $0 == "+" }, radix: 16) else { continue }
                let flags: NSEvent.ModifierFlags = shifted ? .shift : []
                if shifted, let down = event(.flagsChanged, keyCode: 0x38, flags: .shift) {
                    surface.flagsChanged(with: down)
                }
                // 離す NSEvent は離すときに作る（時刻を本物のキーボードと同じにする）
                if let down = event(.keyDown, keyCode: keyCode, flags: flags) {
                    surface.keyDown(with: down)
                }
                try? await Task.sleep(for: .milliseconds(40))
                if let up = event(.keyUp, keyCode: keyCode, flags: flags) {
                    surface.keyUp(with: up)
                }
                if shifted, let up = event(.flagsChanged, keyCode: 0x38, flags: []) {
                    surface.flagsChanged(with: up)
                }
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    static func frontSurfaceView() -> SurfaceNSView? {
        let roots = NSApp.orderedWindows.filter(\.isVisible).compactMap { $0.contentView?.superview ?? $0.contentView }
        return roots.lazy.compactMap(surfaceView(in:)).first
    }

    /// 前面の窓の画面のビューに、スクロールの段を 20 回に分けて渡す。
    static func scroll(from start: CGPoint, by distance: CGSize) {
        guard let surface = frontSurfaceView(), surface.screenSize.width > 0 else {
            NSLog("debug-remote scroll: 画面のビューが見つからない")
            return
        }
        // 端末のポイントをビューのポイントに直す
        let scale = surface.bounds.width / surface.screenSize.width
        let steps = 20
        let step = CGSize(width: distance.width * scale / CGFloat(steps), height: distance.height * scale / CGFloat(steps))
        Task { @MainActor in
            surface.dragScroll(.began, at: start, delta: .zero)
            for _ in 0..<steps {
                try? await Task.sleep(for: .milliseconds(16))
                surface.dragScroll(.changed, at: start, delta: step)
            }
            surface.dragScroll(.ended, at: start, delta: .zero)
        }
    }

    static func surfaceView(in view: NSView) -> SurfaceNSView? {
        if let surface = view as? SurfaceNSView {
            return surface
        }
        return view.subviews.lazy.compactMap(surfaceView(in:)).first
    }
}
#endif
