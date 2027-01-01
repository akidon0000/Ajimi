import Foundation

/// VoiceOver が読み上げる文（の近似）。
///
/// iOS の VoiceOver は「選択状態、ラベル、値、種類（トレイト）、使用不可」の順に読み、
/// 少し間を置いてヒントを読む。種類の言葉は iOS の日本語/英語の VoiceOver に合わせている。
public struct Utterance: Sendable, Hashable, Codable {
    public enum PartKind: String, Sendable, Codable {
        case state
        case label
        case value
        case trait
        case hint
    }

    public struct Part: Sendable, Hashable, Codable {
        public var kind: PartKind
        public var text: String
    }

    public var parts: [Part]
    public var language: OutputLanguage

    /// ヒントを除いた本文。
    public var mainText: String {
        parts.filter { $0.kind != .hint }.map(\.text).joined(separator: language.separator)
    }

    public var hintText: String? {
        let hints = parts.filter { $0.kind == .hint }.map(\.text)
        return hints.isEmpty ? nil : hints.joined(separator: " ")
    }

    /// 字幕に出す全文。ヒントは間を置いて読むので改行で分ける。
    public var fullText: String {
        guard let hintText else { return mainText }
        return mainText.isEmpty ? hintText : "\(mainText)\n\(hintText)"
    }

    /// 何も読まれない（ラベルも値も種類も無い）。
    public var isSilent: Bool {
        parts.allSatisfy { $0.kind == .hint || $0.kind == .state }
    }
}

public enum SpeechComposer {
    public static func utterance(for node: AXNode, language: OutputLanguage = .preferred) -> Utterance {
        var parts = [Utterance.Part]()
        let traits = node.traits

        if traits.contains(.selected) || (node.isSelected && !isToggle(node)) {
            parts.append(.init(kind: .state, text: language.pick("選択済み", "Selected")))
        }
        if let label = trimmed(node.label) {
            parts.append(.init(kind: .label, text: label))
        } else if let placeholder = trimmed(node.placeholder), traits.contains(.textEntry) || isTextField(node) {
            parts.append(.init(kind: .label, text: placeholder))
        }
        if let value = spokenValue(for: node, language: language) {
            parts.append(.init(kind: .value, text: value))
        }
        for word in traitWords(for: node, language: language) {
            parts.append(.init(kind: .trait, text: word))
        }
        if traits.contains(.notEnabled) || !node.isEnabled {
            parts.append(.init(kind: .state, text: language.pick("淡色表示", "Dimmed")))
        }
        if let hint = trimmed(node.hint) {
            parts.append(.init(kind: .hint, text: hint))
        } else if traits.contains(.adjustable) {
            parts.append(.init(
                kind: .hint,
                text: language.pick(
                    "1本指で上または下にスワイプすると値を調整できます。",
                    "Swipe up or down with one finger to adjust the value."
                )
            ))
        }
        return Utterance(parts: parts, language: language)
    }

    static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    static func isToggle(_ node: AXNode) -> Bool {
        ["AXCheckBox", "AXSwitch", "AXToggle"].contains(node.role ?? "")
    }

    static func isTextField(_ node: AXNode) -> Bool {
        ["AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField"].contains(node.role ?? "")
            || node.subrole == "AXSecureTextField"
    }

    static func spokenValue(for node: AXNode, language: OutputLanguage) -> String? {
        guard let value = trimmed(node.value) else { return nil }
        if isToggle(node) {
            switch value {
            case "1": return language.pick("オン", "On")
            case "0": return language.pick("オフ", "Off")
            default: return value
            }
        }
        // テキスト欄の値がプレースホルダーと同じなら、まだ何も入っていない
        if value == node.placeholder, node.label == nil {
            return nil
        }
        if value == node.label {
            return nil
        }
        return value
    }

    /// 種類の言葉。トレイトを優先し、トレイトが無いときだけ mac 側の役割から補う。
    static func traitWords(for node: AXNode, language: OutputLanguage) -> [String] {
        var kinds = [Kind]()
        if node.traits.contains(.button) || node.traits.contains(.keyboardKey) {
            kinds.append(isToggle(node) ? .switchButton : .button)
        }
        if node.traits.contains(.searchField) {
            kinds.append(.searchField)
        } else if node.traits.contains(.textEntry) {
            kinds.append(.textField)
        }
        let others: [(AccessibilityTraits, Kind)] = [(.link, .link), (.header, .heading), (.tabBar, .tabBar), (.image, .image), (.adjustable, .adjustable)]
        kinds += others.filter { node.traits.contains($0.0) }.map(\.1)
        if kinds.isEmpty, let kind = Kind.byRole[node.role ?? ""] {
            kinds = [kind]
        }
        return kinds.map { $0.word(language) }
    }

    /// VoiceOver が読む要素の種類。
    enum Kind {
        case button
        case switchButton
        case link
        case searchField
        case textField
        case heading
        case tabBar
        case image
        case adjustable

        static let byRole: [String: Kind] = [
            "AXButton": .button, "AXPopUpButton": .button, "AXMenuButton": .button,
            "AXCheckBox": .switchButton, "AXSwitch": .switchButton, "AXToggle": .switchButton,
            "AXLink": .link, "AXHeading": .heading, "AXImage": .image,
            "AXSlider": .adjustable, "AXIncrementor": .adjustable, "AXSearchField": .searchField,
            "AXTextField": .textField, "AXTextArea": .textField, "AXSecureTextField": .textField,
            "AXTabGroup": .tabBar, "AXTabBar": .tabBar
        ]

        func word(_ language: OutputLanguage) -> String {
            switch self {
            case .button: language.pick("ボタン", "Button")
            case .switchButton: language.pick("スイッチボタン", "Switch button")
            case .link: language.pick("リンク", "Link")
            case .searchField: language.pick("検索フィールド", "Search field")
            case .textField: language.pick("テキストフィールド", "Text field")
            case .heading: language.pick("見出し", "Heading")
            case .tabBar: language.pick("タブバー", "Tab bar")
            case .image: language.pick("イメージ", "Image")
            case .adjustable: language.pick("調整可能", "Adjustable")
            }
        }
    }
}
