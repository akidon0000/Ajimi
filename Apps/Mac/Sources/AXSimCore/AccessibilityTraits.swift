import Foundation

/// iOS の UIAccessibilityTraits。シミュレーターから届く `AXTraits` の値をそのまま持つ。
/// 公開されているビットと、非公開のビットのうち使うもの（textEntry、isEditing）だけを名前で扱う。
public struct AccessibilityTraits: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let button = AccessibilityTraits(rawValue: 1 << 0)
    public static let link = AccessibilityTraits(rawValue: 1 << 1)
    public static let image = AccessibilityTraits(rawValue: 1 << 2)
    public static let selected = AccessibilityTraits(rawValue: 1 << 3)
    public static let playsSound = AccessibilityTraits(rawValue: 1 << 4)
    public static let keyboardKey = AccessibilityTraits(rawValue: 1 << 5)
    public static let staticText = AccessibilityTraits(rawValue: 1 << 6)
    public static let summaryElement = AccessibilityTraits(rawValue: 1 << 7)
    public static let notEnabled = AccessibilityTraits(rawValue: 1 << 8)
    public static let updatesFrequently = AccessibilityTraits(rawValue: 1 << 9)
    public static let searchField = AccessibilityTraits(rawValue: 1 << 10)
    public static let startsMediaSession = AccessibilityTraits(rawValue: 1 << 11)
    public static let adjustable = AccessibilityTraits(rawValue: 1 << 12)
    public static let allowsDirectInteraction = AccessibilityTraits(rawValue: 1 << 13)
    public static let causesPageTurn = AccessibilityTraits(rawValue: 1 << 14)
    public static let tabBar = AccessibilityTraits(rawValue: 1 << 15)
    public static let header = AccessibilityTraits(rawValue: 1 << 16)
    /// 非公開（UIAccessibilityTraitTextEntry）。テキスト欄に付く。
    public static let textEntry = AccessibilityTraits(rawValue: 1 << 18)
    /// 非公開（UIAccessibilityTraitIsEditing と見ている）。キーボードで入力中のテキスト欄に付く（2026-11-23 に AXSample で確認）。
    public static let isEditing = AccessibilityTraits(rawValue: 1 << 21)

    /// 操作できる要素か。ヒット領域の大きさを確かめる対象を決めるのに使う。
    public var isInteractive: Bool {
        !intersection([.button, .link, .keyboardKey, .adjustable, .searchField, .textEntry]).isEmpty
    }

    /// 名前の付いたビットの一覧（表示の順）。
    public static let named: [(AccessibilityTraits, String)] = [
        (.button, "button"), (.link, "link"), (.image, "image"), (.selected, "selected"),
        (.playsSound, "playsSound"), (.keyboardKey, "keyboardKey"), (.staticText, "staticText"),
        (.summaryElement, "summaryElement"), (.notEnabled, "notEnabled"),
        (.updatesFrequently, "updatesFrequently"), (.searchField, "searchField"),
        (.startsMediaSession, "startsMediaSession"), (.adjustable, "adjustable"),
        (.allowsDirectInteraction, "allowsDirectInteraction"), (.causesPageTurn, "causesPageTurn"),
        (.tabBar, "tabBar"), (.header, "header"), (.textEntry, "textEntry"), (.isEditing, "isEditing")
    ]

    /// `button`、`header` のような名前の一覧。インスペクターと MCP の出力に使う。
    public var names: [String] {
        Self.named.filter { contains($0.0) }.map(\.1)
    }
}
