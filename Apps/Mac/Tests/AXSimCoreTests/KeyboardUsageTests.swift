@testable import AXSimCore
import Testing

struct KeyboardUsageTests {
    @Test("文字と数字のキーを HID の usage code に直す")
    func mapsLettersAndDigits() {
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x00) == 0x04) // a
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x06) == 0x1D) // z
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x12) == 0x1E) // 1
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x19) == 0x26) // 9
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x1D) == 0x27) // 0
    }

    @Test("編集と移動のキー")
    func mapsEditingKeys() {
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x24) == 0x28) // Return
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x33) == 0x2A) // Delete
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x31) == 0x2C) // Space
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x7B) == 0x50) // ←
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x7E) == 0x52) // ↑
    }

    @Test("JIS 配列の英数・かなと、修飾キー")
    func mapsJISAndModifiers() {
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x66) == 0x91) // 英数
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x68) == 0x90) // かな
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x38) == 0xE1) // Shift
        #expect(KeyboardUsage.isModifier(0xE1))
        #expect(!KeyboardUsage.isModifier(0x04))
    }

    @Test("送らないキーは nil")
    func ignoresUnknownKeys() {
        #expect(KeyboardUsage.usage(forMacKeyCode: 0x3F) == nil) // fn
    }

    @Test("どのキーも別々の usage code になる")
    func usagesAreUnique() {
        let usages = (0...0x7F).compactMap { KeyboardUsage.usage(forMacKeyCode: UInt16($0)) }
        #expect(Set(usages).count == usages.count)
    }

    @Test("文字を打つキーと Shift の要否")
    func mapsCharactersToKeystrokes() {
        #expect(KeyboardUsage.keystroke(for: "a")! == (0x04, false))
        #expect(KeyboardUsage.keystroke(for: "Z")! == (0x1D, true))
        #expect(KeyboardUsage.keystroke(for: "0")! == (0x27, false))
        #expect(KeyboardUsage.keystroke(for: "@")! == (0x1F, true))
        #expect(KeyboardUsage.keystroke(for: " ")! == (0x2C, false))
        #expect(KeyboardUsage.keystroke(for: "\n")! == (0x28, false))
        #expect(KeyboardUsage.keystroke(for: "あ") == nil)
    }

    @Test("US 配列の記号はすべて打てる")
    func coversPrintableASCII() {
        let printable = (0x20...0x7E).map { Character(UnicodeScalar(UInt8($0))) }
        #expect(printable.allSatisfy { KeyboardUsage.keystroke(for: $0) != nil })
    }

    @Test("文字を打つキーと、そうでないキーを分ける")
    func classifiesTextKeys() {
        #expect(KeyboardUsage.isText(0x04)) // a
        #expect(KeyboardUsage.isText(0x2C)) // 空白
        #expect(KeyboardUsage.isText(0x38)) // /
        #expect(!KeyboardUsage.isText(0x28)) // Return
        #expect(!KeyboardUsage.isText(0x2A)) // Delete
        #expect(!KeyboardUsage.isText(0x4F)) // →
    }
}
