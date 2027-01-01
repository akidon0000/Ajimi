import AppKit
import AXSimCore

/// 画面のビューのキーボード。ふだんは VoiceOver の操作（矢印で移動、スペースで実行、Esc で戻る）に使い、
/// タッチのモードで iOS の欄が入力中のときだけ、キーをハードウェアキーボードとしてシミュレーターに送る。
/// `NSResponder` の override は本体に置き、扱わなかったキーは本体が `super` に渡す。
extension SurfaceNSView {
    /// キーを押した。扱ったら true。
    /// `replaying` は、預かったキーを流し直すときに true にする（もう一度は預からない）。
    func handleKeyDown(_ event: NSEvent, replaying: Bool = false) -> Bool {
        MainActor.assumeIsolated {
            guard let model else { return false }
            // タップの直後で、欄が入力中になったかまだ分からないときは、分かるまで預かる
            if !replaying, model.shouldHoldKeys {
                let usage = KeyboardUsage.usage(forMacKeyCode: event.keyCode)
                model.holdKey(at: event.timestamp, isText: usage.map(KeyboardUsage.isText) ?? false) { [weak self] in
                    _ = self?.handleKeyDown(event, replaying: true)
                }
                return true
            }
            // iOS の欄が入力中なら、キーをそのまま送る（押し続けたときの繰り返しは iOS がつける）
            if model.forwardsKeyboard, let usage = KeyboardUsage.usage(forMacKeyCode: event.keyCode), !KeyboardUsage.isModifier(usage) {
                if !event.isARepeat {
                    model.keyDown(usage: usage)
                }
                return true
            }
            guard let command = Self.command(forKeyCode: Int(event.keyCode), shift: event.modifierFlags.contains(.shift)) else { return false }
            command(model)
            return true
        }
    }

    /// キーを離した。送っていないキーなら何もしない。入力が終わったあとに離したキーも、押したことを送っていれば離す。
    func handleKeyUp(_ event: NSEvent, replaying: Bool = false) -> Bool {
        guard let usage = KeyboardUsage.usage(forMacKeyCode: event.keyCode) else { return false }
        return MainActor.assumeIsolated {
            guard let model else { return false }
            // 押したほうを預かっているなら、離すほうも順番を守って預かる
            if !replaying, model.hasHeldKeys {
                model.holdKey(at: event.timestamp, isText: false) { [weak self] in _ = self?.handleKeyUp(event, replaying: true) }
                return true
            }
            guard model.keyboard.pressedKeys.contains(usage) else { return false }
            model.keyUp(usage: usage)
            return true
        }
    }

    /// 修飾キーは押したときと離したときの両方でここに来る。送ったかどうかで、押す・離すを決める。
    func handleFlagsChanged(_ event: NSEvent, replaying: Bool = false) -> Bool {
        guard let usage = KeyboardUsage.usage(forMacKeyCode: event.keyCode) else { return false }
        return MainActor.assumeIsolated {
            guard let model else { return false }
            if !replaying, model.shouldHoldKeys {
                model.holdKey(at: event.timestamp, isText: false) { [weak self] in _ = self?.handleFlagsChanged(event, replaying: true) }
                return true
            }
            if usage == KeyboardUsage.capsLock {
                guard model.forwardsKeyboard else { return false }
                model.tapKey(usage: usage)
            } else if model.keyboard.pressedKeys.contains(usage) {
                model.keyUp(usage: usage)
            } else if model.forwardsKeyboard {
                model.keyDown(usage: usage)
            } else {
                return false
            }
            return true
        }
    }

    /// キーボードの受け手でなくなるときに、押したままのキーをすべて離す（修飾キーが押されたままになるのを防ぐ）。
    func releaseKeys() {
        MainActor.assumeIsolated { model?.releaseAllKeys() }
    }

    /// キーと VoiceOver の操作の対応。矢印で移動、スペースで実行、Esc で戻る。
    @MainActor
    private static func command(forKeyCode keyCode: Int, shift: Bool) -> ((AppModel) -> Void)? {
        switch keyCode {
        case 124: { $0.moveNext() } // →
        case 123: { $0.movePrevious() } // ←
        case 126: { $0.adjust(up: true) } // ↑
        case 125: { $0.adjust(up: false) } // ↓
        case 49, 36, 76: { $0.activateFocused() } // Space, Return, Enter
        case 53, 51: { $0.escape() } // Esc, Delete
        case 48: shift ? { $0.movePrevious() } : { $0.moveNext() } // Tab
        case 115: { $0.moveFirst() } // Home
        case 119: { $0.moveLast() } // End
        default: nil
        }
    }
}
