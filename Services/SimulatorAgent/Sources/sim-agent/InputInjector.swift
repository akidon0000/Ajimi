import CoreGraphics
import Foundation
import SimBridge

/// ブラウザから来た操作（`Packages/Protocol` の InputEvent）を、HID のイベントにして端末へ入れる。
/// 呼び出しは 1 本のキューで順に処理する（タップの押す・離すの間で待つため）。
final class InputInjector {
    private let hid: AXSBHIDClient
    private let queue = DispatchQueue(label: "session.input")
    private let accessibility: AXSBAccessibilityClient
    private var active = true

    init(device: AXSBDevice) throws {
        hid = try AXSBHIDClient(device: device)
        try hid.prepare()
        accessibility = AXSBAccessibilityClient(device: device)
    }

    func invalidate() {
        queue.sync { active = false }
        hid.invalidate()
    }

    /// 失敗は `onError` に返す。
    func handle(_ message: [String: Any], onError: @escaping (Error) -> Void) {
        queue.async { [weak self] in
            guard let self, self.active else { return }
            do {
                try self.perform(message)
            } catch {
                onError(error)
            }
        }
    }

    private func perform(_ message: [String: Any]) throws {
        switch message["type"] as? String {
        case "touch": try touch(message)
        case "button":
            let usage: UInt64? = ["home": 0x40, "lock": 0x30, "volumeUp": 0xE9, "volumeDown": 0xEA][message["name"] as? String ?? ""]
            if let usage { try press(page: 0x0C, usage: usage) }
        case "keyDown": try key(message["key"] as? String, down: true)
        case "keyUp": try key(message["key"] as? String, down: false)
        case "textInput":
            if let text = message["text"] as? String { try type(text) }
        default: break
        }
    }

    // MARK: - タッチ

    private func point(_ message: [String: Any], _ x: String, _ y: String) -> CGPoint? {
        guard let px = (message[x] as? NSNumber)?.doubleValue, let py = (message[y] as? NSNumber)?.doubleValue else { return nil }
        return CGPoint(x: min(max(px, 0), 1), y: min(max(py, 0), 1))
    }

    private enum Phase: UInt64 {
        case down = 0, move = 1, up = 2
    }

    private func send(_ point: CGPoint, _ phase: Phase) throws {
        try hid.sendTouchPointOne(point, pointTwo: .zero, hasPointTwo: false, eventType: phase.rawValue, edge: 0)
    }

    private func touch(_ message: [String: Any]) throws {
        guard let p = point(message, "x", "y") else { return }
        switch message["action"] as? String {
        case "touchStart": try send(p, .down)
        case "touchMove": try send(p, .move)
        case "touchEnd": try send(p, .up)
        case "tap":
            try send(p, .down)
            Thread.sleep(forTimeInterval: 0.06)
            try send(p, .up)
        case "swipe":
            guard let q = point(message, "x2", "y2") else { return }
            let steps = 15
            try send(p, .down)
            for step in 1...steps {
                Thread.sleep(forTimeInterval: 0.016)
                let t = Double(step) / Double(steps)
                try send(CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), .move)
            }
            try send(q, .up)
        default: break
        }
    }

    // MARK: - キー

    private func button(_ usage: UInt64, down: Bool, page: UInt64 = Keyboard.page) throws {
        try hid.sendButtonUsagePage(page, usageCode: usage, down: down)
    }

    private func press(page: UInt64 = Keyboard.page, usage: UInt64, hold: TimeInterval = 0.05) throws {
        try button(usage, down: true, page: page)
        Thread.sleep(forTimeInterval: hold)
        try button(usage, down: false, page: page)
    }

    private func key(_ name: String?, down: Bool) throws {
        guard let name else { return }
        if let usage = Keyboard.usage(forKeyName: name) {
            try button(usage, down: down)
        } else if name.count == 1, let stroke = Keyboard.stroke(for: Character(name)) {
            if down, stroke.shift { try button(Keyboard.leftShift, down: true) }
            try button(stroke.usage, down: down)
            if !down, stroke.shift { try button(Keyboard.leftShift, down: false) }
        }
    }

    private func type(_ stroke: Keyboard.Stroke) throws {
        if stroke.shift { try button(Keyboard.leftShift, down: true) }
        try press(usage: stroke.usage, hold: 0.015)
        if stroke.shift { try button(Keyboard.leftShift, down: false) }
        Thread.sleep(forTimeInterval: 0.01)
    }

    /// 文字を打つ。HID のキーに直せる文字（英数字と記号）はキーで打ち、
    /// 直せない文字（日本語など）は、編集中の欄にアクセシビリティで書き足す（ADR 0009）。
    private func type(_ text: String) throws {
        var unkeyable = ""
        for character in text {
            if let stroke = Keyboard.stroke(for: character) {
                try insert(&unkeyable)
                try type(stroke)
            } else {
                unkeyable.append(character)
            }
        }
        try insert(&unkeyable)
    }

    /// 編集中の欄（アクセシビリティのフォーカス）の値の末尾に書き足す。カーソルの位置は見ない。
    /// ペースト（Cmd+V）は使わない。iOS が「ほかのアプリからペースト」の許可を求めて止まる。
    private func insert(_ text: inout String) throws {
        guard !text.isEmpty else { return }
        defer { text = "" }
        let tree = try accessibility.snapshot(withMaxDepth: 60)
        guard let focusedID = tree["focusedElementID"] as? String, let field = Self.find(focusedID, in: tree) else {
            throw ShellError(description: "文字を入れる欄が見つからない。入力欄をタップしてから打つ")
        }
        // 空の欄は、見本の文字（プレースホルダー）が値として返る
        let value = field["value"] as? String ?? ""
        let current = value == field["placeholder"] as? String ? "" : value
        try accessibility.setValue(current + text, onElement: focusedID)
    }

    private static func find(_ id: String, in node: [String: Any]) -> [String: Any]? {
        if node["id"] as? String == id { return node }
        for child in node["children"] as? [[String: Any]] ?? [] {
            if let found = find(id, in: child) { return found }
        }
        return nil
    }
}
