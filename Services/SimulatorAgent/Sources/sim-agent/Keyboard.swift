import Foundation

/// 文字とキー名を HID の usage（キーボードのページ 0x07）に直す。
enum Keyboard {
    static let page: UInt64 = 0x07
    static let leftShift: UInt64 = 0xE1

    struct Stroke {
        var usage: UInt64
        var shift: Bool
    }

    static func stroke(for character: Character) -> Stroke? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return nil }
        let value = scalar.value
        switch value {
        case 0x61...0x7A: return Stroke(usage: UInt64(value - 0x61 + 0x04), shift: false)
        case 0x41...0x5A: return Stroke(usage: UInt64(value - 0x41 + 0x04), shift: true)
        case 0x31...0x39: return Stroke(usage: UInt64(value - 0x31 + 0x1E), shift: false)
        case 0x30: return Stroke(usage: 0x27, shift: false)
        case 0x20: return Stroke(usage: 0x2C, shift: false)
        case 0x0A, 0x0D: return Stroke(usage: 0x28, shift: false)
        case 0x09: return Stroke(usage: 0x2B, shift: false)
        default: break
        }
        let plain: [Character: UInt64] = ["-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34, "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38]
        let shifted: [Character: UInt64] = [
            "!": 0x1E, "@": 0x1F, "#": 0x20, "$": 0x21, "%": 0x22, "^": 0x23, "&": 0x24, "*": 0x25, "(": 0x26, ")": 0x27,
            "_": 0x2D, "+": 0x2E, "{": 0x2F, "}": 0x30, "|": 0x31, ":": 0x33, "\"": 0x34, "~": 0x35, "<": 0x36, ">": 0x37, "?": 0x38
        ]
        if let usage = plain[character] { return Stroke(usage: usage, shift: false) }
        if let usage = shifted[character] { return Stroke(usage: usage, shift: true) }
        return nil
    }

    /// `KeyboardEvent.key` の名前から。
    static func usage(forKeyName name: String) -> UInt64? {
        switch name {
        case "Enter": 0x28
        case "Escape": 0x29
        case "Backspace": 0x2A
        case "Tab": 0x2B
        case " ", "Space": 0x2C
        case "ArrowRight": 0x4F
        case "ArrowLeft": 0x50
        case "ArrowDown": 0x51
        case "ArrowUp": 0x52
        case "Delete": 0x4C
        default: nil
        }
    }
}
