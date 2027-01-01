import Testing
@testable import sim_agent

struct KeyboardTests {
    @Test("文字は、英語キーボードのキーと Shift に直す", arguments: [
        ("a", 0x04, false), ("Z", 0x1D, true), ("1", 0x1E, false), ("0", 0x27, false), (" ", 0x2C, false),
        ("\n", 0x28, false), ("-", 0x2D, false), ("_", 0x2D, true), ("@", 0x1F, true), ("?", 0x38, true)
    ] as [(Character, UInt64, Bool)])
    func stroke(character: Character, usage: UInt64, shift: Bool) throws {
        let stroke = try #require(Keyboard.stroke(for: character))
        #expect(stroke.usage == usage)
        #expect(stroke.shift == shift)
    }

    @Test("キーの無い文字は nil にして、アクセシビリティで入れる側に回す", arguments: ["あ", "é", "👍🏽"] as [Character])
    func noStroke(character: Character) {
        #expect(Keyboard.stroke(for: character) == nil)
    }

    @Test("ブラウザのキー名を直す。知らない名前は nil")
    func keyName() {
        #expect(Keyboard.usage(forKeyName: "Enter") == 0x28)
        #expect(Keyboard.usage(forKeyName: "ArrowUp") == 0x52)
        #expect(Keyboard.usage(forKeyName: "F13") == nil)
    }
}
