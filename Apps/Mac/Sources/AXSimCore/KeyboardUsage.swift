import Foundation

/// Mac のキーコード（`NSEvent.keyCode`、Carbon の kVK_*）を、HID の keyboard page（0x07）の usage code に直す。
/// 文字ではなくキーの位置で対応させるので、文字の並び（US か JIS か）と日本語の変換は iOS の側で決まる。
public enum KeyboardUsage {
    /// usage code を返す。送らないキー（fn など）は nil。
    public static func usage(forMacKeyCode keyCode: UInt16) -> UInt64? {
        table[keyCode]
    }

    /// 文字を打つキーか（英字・数字・空白・記号と、JIS 配列の文字のキー）。Return、Delete、矢印などは含まない。
    public static func isText(_ usage: UInt64) -> Bool {
        (0x04...0x27).contains(usage) || (0x2C...0x38).contains(usage) || [0x64, 0x87, 0x89].contains(usage)
    }

    /// 修飾キーか（`flagsChanged` で届くキー）。
    public static func isModifier(_ usage: UInt64) -> Bool {
        (0xE0...0xE7).contains(usage)
    }

    /// Caps Lock。押すたびに入・切が変わるので、押して離すを 1 回で送る。
    public static let capsLock: UInt64 = 0x39
    public static let leftShift: UInt64 = 0xE1

    /// 1 文字を打つキー（usage code と Shift の要否）。英字・数字・空白はどの配列でも同じ位置。
    /// 記号は US 配列の位置で返すので、iOS のハードウェアキーボードの配列が US 以外だと別の記号になる。打てない文字は nil。
    public static func keystroke(for character: Character) -> (usage: UInt64, shift: Bool)? {
        guard let ascii = character.asciiValue else { return nil }
        switch character {
        case "a"..."z": return (0x04 + UInt64(ascii - Character("a").asciiValue!), false)
        case "A"..."Z": return (0x04 + UInt64(ascii - Character("A").asciiValue!), true)
        case "1"..."9": return (0x1E + UInt64(ascii - Character("1").asciiValue!), false)
        case "0": return (0x27, false)
        default: return symbols[character]
        }
    }

    /// 名前で押すキー（MCP の press_key）。
    public static let namedKeys: [String: UInt64] = [
        "return": 0x28, "escape": 0x29, "delete": 0x2A, "tab": 0x2B, "space": 0x2C,
        "forward_delete": 0x4C, "home": 0x4A, "end": 0x4D, "page_up": 0x4B, "page_down": 0x4E,
        "right": 0x4F, "left": 0x50, "down": 0x51, "up": 0x52
    ]

    private static let symbols: [Character: (usage: UInt64, shift: Bool)] = [
        " ": (0x2C, false), "\n": (0x28, false), "\t": (0x2B, false),
        "-": (0x2D, false), "_": (0x2D, true), "=": (0x2E, false), "+": (0x2E, true),
        "[": (0x2F, false), "{": (0x2F, true), "]": (0x30, false), "}": (0x30, true),
        "\\": (0x31, false), "|": (0x31, true), ";": (0x33, false), ":": (0x33, true),
        "'": (0x34, false), "\"": (0x34, true), "`": (0x35, false), "~": (0x35, true),
        ",": (0x36, false), "<": (0x36, true), ".": (0x37, false), ">": (0x37, true),
        "/": (0x38, false), "?": (0x38, true),
        "!": (0x1E, true), "@": (0x1F, true), "#": (0x20, true), "$": (0x21, true), "%": (0x22, true),
        "^": (0x23, true), "&": (0x24, true), "*": (0x25, true), "(": (0x26, true), ")": (0x27, true)
    ]

    private static let table: [UInt16: UInt64] = {
        var table = [UInt16: UInt64]()
        // 文字（kVK_ANSI_A など）。並びはキーボードの物理的な位置の番号
        let letters: [(UInt16, Character)] = [
            (0x00, "a"), (0x0B, "b"), (0x08, "c"), (0x02, "d"), (0x0E, "e"), (0x03, "f"), (0x05, "g"),
            (0x04, "h"), (0x22, "i"), (0x26, "j"), (0x28, "k"), (0x25, "l"), (0x2E, "m"), (0x2D, "n"),
            (0x1F, "o"), (0x23, "p"), (0x0C, "q"), (0x0F, "r"), (0x01, "s"), (0x11, "t"), (0x20, "u"),
            (0x09, "v"), (0x0D, "w"), (0x07, "x"), (0x10, "y"), (0x06, "z")
        ]
        for (keyCode, letter) in letters {
            table[keyCode] = 0x04 + UInt64(letter.asciiValue! - Character("a").asciiValue!)
        }
        // 数字の段（1〜9 は 0x1E〜0x26、0 は 0x27）
        let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
        for (offset, keyCode) in digits.enumerated() {
            table[keyCode] = 0x1E + UInt64(offset)
        }
        table[0x1D] = 0x27
        let others: [UInt16: UInt64] = [
            0x24: 0x28, // Return
            0x35: 0x29, // Escape
            0x33: 0x2A, // Delete（Backspace）
            0x30: 0x2B, // Tab
            0x31: 0x2C, // Space
            0x1B: 0x2D, // -
            0x18: 0x2E, // =
            0x21: 0x2F, // [
            0x1E: 0x30, // ]
            0x2A: 0x31, // \
            0x29: 0x33, // ;
            0x27: 0x34, // '
            0x32: 0x35, // `
            0x2B: 0x36, // ,
            0x2F: 0x37, // .
            0x2C: 0x38, // /
            0x39: 0x39, // Caps Lock
            0x0A: 0x64, // ISO の § キー
            // ファンクションキー
            0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F,
            0x62: 0x40, 0x64: 0x41, 0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,
            // 移動
            0x73: 0x4A, // Home
            0x74: 0x4B, // Page Up
            0x75: 0x4C, // Forward Delete
            0x77: 0x4D, // End
            0x79: 0x4E, // Page Down
            0x7C: 0x4F, // →
            0x7B: 0x50, // ←
            0x7D: 0x51, // ↓
            0x7E: 0x52, // ↑
            // テンキー
            0x47: 0x53, 0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,
            0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E,
            0x59: 0x5F, 0x5B: 0x60, 0x5C: 0x61, 0x52: 0x62, 0x41: 0x63, 0x51: 0x67,
            // JIS 配列
            0x5E: 0x87, // _（ろ）
            0x5D: 0x89, // ¥
            0x68: 0x90, // かな（LANG1）
            0x66: 0x91, // 英数（LANG2）
            // 修飾キー
            0x3B: 0xE0, // Control
            0x38: 0xE1, // Shift
            0x3A: 0xE2, // Option
            0x37: 0xE3, // Command
            0x3E: 0xE4, // 右 Control
            0x3C: 0xE5, // 右 Shift
            0x3D: 0xE6, // 右 Option
            0x36: 0xE7 // 右 Command
        ]
        table.merge(others) { _, new in new }
        return table
    }()
}
