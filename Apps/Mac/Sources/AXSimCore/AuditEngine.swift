import CoreGraphics
import Foundation

/// 監査で見つかった問題 1 件。
public struct AuditIssue: Sendable, Hashable, Codable, Identifiable {
    public enum Severity: String, Sendable, Codable, Comparable, CaseIterable {
        case error
        case warning
        case info

        private var rank: Int {
            switch self {
            case .error: 0
            case .warning: 1
            case .info: 2
            }
        }

        public static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rank < rhs.rank
        }
    }

    /// 規則。Accessibility Inspector の監査項目に寄せて名前を付けている。
    public enum Rule: String, Sendable, Codable, CaseIterable {
        case missingLabel
        case placeholderOnlyLabel
        case smallHitTarget
        case labelContainsTrait
        case imageNameLabel
        case duplicateLabel
        case adjustableWithoutValue
        case notInNavigationOrder
        case notHitTestable
        case lowContrast
        case noHeadings
        case dynamicTypeUnsupported
        case textClippedAtLargeSize
        case textOverlapsAtLargeSize
    }

    public var id: String {
        "\(rule.rawValue):\(elementID ?? "screen")"
    }

    public var rule: Rule
    public var severity: Severity
    public var elementID: String?
    public var frame: CGRect?
    public var title: String
    public var detail: String
    public var suggestion: String
}

/// 監査の入力。画像とヒットテストは無くてもよい（その規則を飛ばす）。
public struct AuditInput: Sendable {
    public var snapshot: AXSnapshot
    /// 画面の画像。コントラストを測るのに使う。
    public var screenImage: CGImage?
    /// 要素の中心をヒットテストした結果（要素 ID → 当たった要素 ID）。
    public var hitTestResults: [String: String]?
    public var language: OutputLanguage

    public init(
        snapshot: AXSnapshot,
        screenImage: CGImage? = nil,
        hitTestResults: [String: String]? = nil,
        language: OutputLanguage = .preferred
    ) {
        self.snapshot = snapshot
        self.screenImage = screenImage
        self.hitTestResults = hitTestResults
        self.language = language
    }
}

public enum AuditEngine {
    /// Apple の Human Interface Guidelines が勧める最小のヒット領域（ポイント）。
    public static let minimumHitTarget: CGFloat = 44

    public static func run(_ input: AuditInput) -> [AuditIssue] {
        let order = VoiceOverOrder(snapshot: input.snapshot)
        let language = input.language
        var issues = [AuditIssue]()
        for node in order.stops {
            issues += labelIssues(for: node, language: language)
            if let issue = hitTargetIssue(for: node, language: language) {
                issues.append(issue)
            }
        }
        issues += duplicateLabelIssues(stops: order.stops, language: language)
        issues += order.unreachable.map { node in
            makeIssue(.notInNavigationOrder, .warning, node, language)
        }
        if let hits = input.hitTestResults {
            issues += hitTestIssues(stops: order.stops, hits: hits, snapshot: input.snapshot, language: language)
        }
        if let image = input.screenImage {
            issues += contrastIssues(stops: order.stops, image: image, snapshot: input.snapshot, language: language)
        }
        if order.stops.count >= 8, !order.stops.contains(where: { $0.traits.contains(.header) || $0.role == "AXHeading" }) {
            issues.append(makeIssue(.noHeadings, .info, nil, language))
        }
        return issues.sorted { lhs, rhs in
            if lhs.severity != rhs.severity {
                return lhs.severity < rhs.severity
            }
            return (lhs.frame?.minY ?? 0) < (rhs.frame?.minY ?? 0)
        }
    }

    // MARK: - 規則

    static func labelIssues(for node: AXNode, language: OutputLanguage) -> [AuditIssue] {
        var issues = [AuditIssue]()
        let label = SpeechComposer.trimmed(node.label)
        let value = SpeechComposer.trimmed(node.value)
        if label == nil, value == nil {
            if SpeechComposer.trimmed(node.placeholder) != nil {
                issues.append(makeIssue(.placeholderOnlyLabel, .warning, node, language))
            } else {
                issues.append(makeIssue(.missingLabel, .error, node, language))
            }
        }
        if let label {
            if labelContainsTrait(label: label, node: node) {
                issues.append(makeIssue(.labelContainsTrait, .warning, node, language))
            }
            if looksLikeFileName(label) {
                issues.append(makeIssue(.imageNameLabel, .warning, node, language))
            }
        }
        if node.traits.contains(.adjustable), value == nil {
            issues.append(makeIssue(.adjustableWithoutValue, .warning, node, language))
        }
        return issues
    }

    static func hitTargetIssue(for node: AXNode, language: OutputLanguage) -> AuditIssue? {
        let interactiveRoles: Set = ["AXButton", "AXLink", "AXCheckBox", "AXSwitch", "AXSlider", "AXTextField", "AXSearchField"]
        guard node.traits.isInteractive || interactiveRoles.contains(node.role ?? "") else { return nil }
        let tolerance: CGFloat = 0.5
        guard node.frame.width + tolerance < minimumHitTarget || node.frame.height + tolerance < minimumHitTarget else {
            return nil
        }
        // 両方の辺が足りない、またはどちらかが 24pt 未満なら警告。片方だけ少し足りないのは参考に留める
        // （行全体が押せるテキスト欄やスイッチの行は、縦が 44pt 未満でも押し間違えにくい）
        let shortSide = min(node.frame.width, node.frame.height)
        let bothShort = node.frame.width < minimumHitTarget && node.frame.height < minimumHitTarget
        let severity: AuditIssue.Severity = bothShort || shortSide < 24 ? .warning : .info
        var issue = makeIssue(.smallHitTarget, severity, node, language)
        let size = String(format: "%.0f×%.0f pt", node.frame.width, node.frame.height)
        issue.detail = "\(issue.detail) (\(size))"
        return issue
    }

    /// ラベルが種類の言葉で終わる・種類の言葉そのもの（「閉じるボタン」「Close button」）。
    static func labelContainsTrait(label: String, node: AXNode) -> Bool {
        var words = [String]()
        if node.traits.contains(.button) || node.role == "AXButton" {
            words += ["ボタン", "button", "btn"]
        }
        if node.traits.contains(.link) || node.role == "AXLink" {
            words += ["リンク", "link"]
        }
        if node.traits.contains(.image) || node.role == "AXImage" {
            words += ["画像", "イメージ", "image", "icon", "アイコン"]
        }
        if node.traits.contains(.header) || node.role == "AXHeading" {
            words += ["見出し", "heading"]
        }
        let lowered = label.lowercased()
        return words.contains { lowered.hasSuffix($0) }
    }

    /// 画像の名前がそのままラベルになっているように見えるか（ic_close、btnBack、icon-close.png など）。
    static func looksLikeFileName(_ label: String) -> Bool {
        if label.contains(" ") || label.contains("、") {
            return false
        }
        // 「Wi-Fi」「E-mail」のような普通の言葉を拾わないよう、ハイフンは画像らしい接頭辞のときだけ見る
        let patterns = [
            #"^[A-Za-z0-9]+(_[A-Za-z0-9]+)+$"#, // ic_close / tab_home_selected
            #"^(ic|icon|img|image|btn|button|bg|logo|asset)-[a-z0-9-]+$"#, // icon-close
            #"^[a-z]+[A-Z][A-Za-z0-9]*$"#, // btnBack / iconClose
            #"\.(png|jpe?g|pdf|svg|heic)$"#
        ]
        return patterns.contains { label.range(of: $0, options: .regularExpression) != nil }
    }

    static func duplicateLabelIssues(stops: [AXNode], language: OutputLanguage) -> [AuditIssue] {
        let interactive = stops.filter { $0.traits.isInteractive || $0.role == "AXButton" || $0.role == "AXLink" }
        let grouped = Dictionary(grouping: interactive) { node -> String in
            "\(node.label ?? "")|\(node.value ?? "")|\(node.hint ?? "")"
        }
        return grouped.filter { key, nodes in nodes.count > 1 && key != "||" }.flatMap { _, nodes in
            nodes.map { node in
                var issue = makeIssue(.duplicateLabel, .info, node, language)
                issue.detail = "\(issue.detail) (\(nodes.count))"
                return issue
            }
        }
    }

    static func hitTestIssues(stops: [AXNode], hits: [String: String], snapshot: AXSnapshot, language: OutputLanguage) -> [AuditIssue] {
        let parents = snapshot.parentByID
        func isRelated(_ hit: String, _ target: String) -> Bool {
            if hit == target {
                return true
            }
            // 当たった要素が対象の祖先か子孫なら、指でなぞったときに対象へ届く
            var cursor: String? = parents[hit]
            while let current = cursor {
                if current == target {
                    return true
                }
                cursor = parents[current]
            }
            cursor = parents[target]
            while let current = cursor {
                if current == hit {
                    return true
                }
                cursor = parents[current]
            }
            return false
        }
        return stops.compactMap { node in
            guard let hit = hits[node.id] else { return nil }
            return isRelated(hit, node.id) ? nil : makeIssue(.notHitTestable, .warning, node, language)
        }
    }

    static func contrastIssues(stops: [AXNode], image: CGImage, snapshot: AXSnapshot, language: OutputLanguage) -> [AuditIssue] {
        guard let analyzer = ContrastAnalyzer(image: image), snapshot.screenSize.width > 0 else { return [] }
        let scale = CGFloat(image.width) / snapshot.screenSize.width
        return stops.compactMap { node in
            guard isTextLike(node) else { return nil }
            let rect = CGRect(
                x: node.frame.minX * scale,
                y: node.frame.minY * scale,
                width: node.frame.width * scale,
                height: node.frame.height * scale
            )
            guard let result = analyzer.analyze(rect: rect) else { return nil }
            // 大きな文字（18pt 以上の目安として高さ 24pt 以上）は 3:1、それ以外は 4.5:1
            let required = node.frame.height >= 24 && !node.traits.contains(.button) ? 3.0 : 4.5
            guard result.ratio < required else { return nil }
            var issue = makeIssue(.lowContrast, .warning, node, language)
            issue.detail = String(
                format: "%@ (%.2f:1 < %.1f:1, %@ / %@)",
                issue.detail,
                result.ratio,
                required,
                result.foreground.hex,
                result.background.hex
            )
            return issue
        }
    }

    static func isTextLike(_ node: AXNode) -> Bool {
        if node.traits.contains(.image) || node.role == "AXImage" {
            return false
        }
        if node.traits.contains(.textEntry) {
            return false
        }
        guard SpeechComposer.trimmed(node.label) != nil else { return false }
        return node.traits.contains(.staticText) || node.traits.contains(.header) || node.role == "AXStaticText"
            || node.role == "AXHeading"
    }

    // MARK: - 文言

    static func makeIssue(_ rule: AuditIssue.Rule, _ severity: AuditIssue.Severity, _ node: AXNode?, _ language: OutputLanguage) -> AuditIssue {
        let text = AuditText.text(for: rule, language: language)
        return AuditIssue(
            rule: rule,
            severity: severity,
            elementID: node?.id,
            frame: node?.frame,
            title: text.title,
            detail: text.detail,
            suggestion: text.suggestion
        )
    }
}
