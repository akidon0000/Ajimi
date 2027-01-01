import CoreGraphics
import Foundation

/// アクセシビリティツリーの 1 要素。座標は端末のポイント単位（左上原点）。
public struct AXNode: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var role: String?
    public var subrole: String?
    public var roleDescription: String?
    public var label: String?
    public var value: String?
    public var hint: String?
    public var identifier: String?
    public var placeholder: String?
    public var className: String?
    public var language: String?
    /// その要素を表示している UIViewController の説明（AXViewControllerDescription）。画面の名前を知るのに使う。
    public var viewController: String?
    public var frame: CGRect
    public var traits: AccessibilityTraits
    public var isEnabled: Bool
    public var isSelected: Bool
    /// シミュレーターの中で本物の VoiceOver などが今この要素にいるか。
    public var isAssistiveTechnologyFocused: Bool
    public var isExpanded: Bool?
    public var headingLevel: Int?
    public var customContent: [CustomContent]
    public var userInputLabels: [String]
    public var actions: [String]
    /// VoiceOver が子を辿る順（要素の ID）。無ければ `children` の順。
    public var navigationOrder: [String]?
    public var children: [AXNode]

    public struct CustomContent: Sendable, Hashable, Codable {
        public var label: String
        public var value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public init(
        id: String,
        role: String? = nil,
        subrole: String? = nil,
        roleDescription: String? = nil,
        label: String? = nil,
        value: String? = nil,
        hint: String? = nil,
        identifier: String? = nil,
        placeholder: String? = nil,
        className: String? = nil,
        language: String? = nil,
        viewController: String? = nil,
        frame: CGRect = .zero,
        traits: AccessibilityTraits = [],
        isEnabled: Bool = true,
        isSelected: Bool = false,
        isAssistiveTechnologyFocused: Bool = false,
        isExpanded: Bool? = nil,
        headingLevel: Int? = nil,
        customContent: [CustomContent] = [],
        userInputLabels: [String] = [],
        actions: [String] = [],
        navigationOrder: [String]? = nil,
        children: [AXNode] = []
    ) {
        self.id = id
        self.role = role
        self.subrole = subrole
        self.roleDescription = roleDescription
        self.label = label
        self.value = value
        self.hint = hint
        self.identifier = identifier
        self.placeholder = placeholder
        self.className = className
        self.language = language
        self.viewController = viewController
        self.frame = frame
        self.traits = traits
        self.isEnabled = isEnabled
        self.isSelected = isSelected
        self.isAssistiveTechnologyFocused = isAssistiveTechnologyFocused
        self.isExpanded = isExpanded
        self.headingLevel = headingLevel
        self.customContent = customContent
        self.userInputLabels = userInputLabels
        self.actions = actions
        self.navigationOrder = navigationOrder
        self.children = children
    }

    public var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    /// 表示用の短い名前。ラベル、値、識別子、役割の順に探す。
    public var displayName: String {
        for candidate in [label, value, placeholder, identifier, roleDescription, role] {
            if let candidate, !candidate.isEmpty {
                return candidate
            }
        }
        return id
    }

    /// 自分と子孫を深さ優先で並べる。
    public var flattened: [AXNode] {
        var result = [AXNode]()
        func visit(_ node: AXNode) {
            result.append(node)
            node.children.forEach(visit)
        }
        visit(self)
        return result
    }
}

/// ブリッジが返す辞書から AXNode を作る。
public enum AXNodeDecoder {
    public static func decode(_ dictionary: [String: Any]) -> AXNode {
        func string(_ key: String) -> String? {
            guard let value = dictionary[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        func flag(_ key: String) -> Bool? {
            (dictionary[key] as? NSNumber)?.boolValue
        }
        let customContent = (dictionary["customContent"] as? [String] ?? []).map(customContent(from:))
        let children = (dictionary["children"] as? [[String: Any]] ?? []).map(decode)
        return AXNode(
            id: dictionary["id"] as? String ?? UUID().uuidString,
            role: string("role"),
            subrole: string("subrole"),
            roleDescription: string("roleDescription"),
            label: string("label"),
            value: normalizedValue(string("value")),
            hint: string("hint"),
            identifier: string("identifier"),
            placeholder: string("placeholder"),
            className: string("className"),
            language: string("language"),
            viewController: string("viewController"),
            frame: frame(from: dictionary["frame"]),
            traits: AccessibilityTraits(rawValue: (dictionary["traits"] as? NSNumber)?.uint64Value ?? 0),
            isEnabled: flag("AXEnabled") ?? true,
            isSelected: flag("AXSelected") ?? false,
            isAssistiveTechnologyFocused: flag("AXiOSAssistiveTechnologyFocused") ?? false,
            isExpanded: flag("AXExpanded"),
            headingLevel: (dictionary["headingLevel"] as? NSNumber)?.intValue,
            customContent: customContent,
            userInputLabels: dictionary["userInputLabels"] as? [String] ?? [],
            actions: dictionary["actions"] as? [String] ?? [],
            navigationOrder: dictionary["navigationOrder"] as? [String],
            children: children
        )
    }

    static func frame(from value: Any?) -> CGRect {
        guard let numbers = value as? [NSNumber], numbers.count == 4 else { return .zero }
        return CGRect(x: numbers[0].doubleValue, y: numbers[1].doubleValue, width: numbers[2].doubleValue, height: numbers[3].doubleValue)
    }

    /// ブリッジは「ラベル<TAB>値」の 1 行で渡す。
    static func customContent(from line: String) -> AXNode.CustomContent {
        let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return AXNode.CustomContent(label: parts.first ?? "", value: parts.count > 1 ? parts[1] : "")
    }

    /// 値を設定していない調整可能な要素には NaN が届く。読み上げに出ない値は捨てる。
    static func normalizedValue(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.lowercased() != "nan" else { return nil }
        return value
    }
}

/// ある瞬間の画面のツリー。
public struct AXSnapshot: Sendable, Codable {
    /// 根。索引（`allNodes`、`node(id:)`）は作ったときに組むので、あとから差し替えない。
    public let root: AXNode
    public var capturedAt: Date
    /// 本物の VoiceOver などの支援技術のカーソルがいる要素（アプリの AXFocusedUIElement）。
    public var assistiveFocusID: String?
    /// 根から深さ優先に並べたすべての要素。
    public let allNodes: [AXNode]
    /// ID から要素を引く表。同じ ID が 2 度出てきたら、先に出たほうを使う。
    private let nodesByID: [String: AXNode]

    private enum CodingKeys: String, CodingKey {
        case root
        case capturedAt
        case assistiveFocusID
    }

    public init(root: AXNode, capturedAt: Date = Date(), assistiveFocusID: String? = nil) {
        self.root = root
        self.capturedAt = capturedAt
        self.assistiveFocusID = assistiveFocusID
        allNodes = root.flattened
        nodesByID = Dictionary(allNodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            root: container.decode(AXNode.self, forKey: .root),
            capturedAt: container.decode(Date.self, forKey: .capturedAt),
            assistiveFocusID: container.decodeIfPresent(String.self, forKey: .assistiveFocusID)
        )
    }

    /// 本物の VoiceOver のカーソルがこの要素にあるか。
    public func isAssistiveFocused(_ node: AXNode) -> Bool {
        node.isAssistiveTechnologyFocused || (assistiveFocusID != nil && node.id == assistiveFocusID)
    }

    /// 画面の大きさ（ポイント）。アプリ要素の frame を使う。
    public var screenSize: CGSize {
        root.frame.size
    }

    /// 子も大きさも無いアプリ要素だけのツリー。シミュレーターの中のブリッジが崩れると、
    /// エラーにならずにこの形で返り続けることがある（2026-11-23 にホーム画面で、子が無いことを確認した。
    /// 大きさが 0 だったことは、同じ間タッチが送られなかったことからの推定）。
    /// 要素が 1 つも無い画面でも、アプリ要素には画面の大きさがあるので、こちらには当たらない。
    public var isHollow: Bool {
        root.children.isEmpty && (root.frame.width <= 0 || root.frame.height <= 0)
    }

    public func node(id: String) -> AXNode? {
        nodesByID[id]
    }

    /// 親子関係を ID で引く表。
    public var parentByID: [String: String] {
        var result = [String: String]()
        for node in allNodes {
            for child in node.children {
                result[child.id] = node.id
            }
        }
        return result
    }
}
