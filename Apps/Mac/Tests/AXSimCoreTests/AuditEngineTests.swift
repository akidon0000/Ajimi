@testable import AXSimCore
import CoreGraphics
import Testing

struct AuditEngineTests {
    private func audit(_ children: [AXNode], hits: [String: String]? = nil) -> [AuditIssue] {
        let root = AXNode(id: "app", frame: CGRect(x: 0, y: 0, width: 400, height: 800), children: children)
        return AuditEngine.run(AuditInput(snapshot: AXSnapshot(root: root), hitTestResults: hits, language: .japanese))
    }

    private func rules(_ issues: [AuditIssue], for id: String) -> Set<AuditIssue.Rule> {
        Set(issues.filter { $0.elementID == id }.map(\.rule))
    }

    @Test("説明の無いボタンはエラー")
    func missingLabelIsError() {
        let issues = audit([AXNode(id: "b", role: "AXButton", frame: CGRect(x: 0, y: 0, width: 60, height: 60), traits: .button)])
        let issue = issues.first { $0.rule == .missingLabel }
        #expect(issue?.severity == .error)
    }

    @Test("プレースホルダーだけのテキスト欄は警告")
    func placeholderOnlyIsWarning() {
        let field = AXNode(id: "f", role: "AXTextField", placeholder: "メール", frame: CGRect(x: 0, y: 0, width: 300, height: 44), traits: .textEntry)
        #expect(rules(audit([field]), for: "f") == [.placeholderOnlyLabel])
    }

    @Test("小さいボタンは警告で片方だけ足りないのは参考")
    func hitTargetSeverity() {
        let small = AXNode(id: "s", label: "星", frame: CGRect(x: 0, y: 0, width: 24, height: 24), traits: .button)
        let wide = AXNode(id: "w", label: "送る", frame: CGRect(x: 0, y: 100, width: 300, height: 36), traits: .button)
        let issues = audit([small, wide])
        #expect(issues.first { $0.elementID == "s" && $0.rule == .smallHitTarget }?.severity == .warning)
        #expect(issues.first { $0.elementID == "w" && $0.rule == .smallHitTarget }?.severity == .info)
    }

    @Test("静的なテキストはヒット領域を見ない")
    func staticTextSkipsHitTarget() {
        let text = AXNode(id: "t", label: "説明", frame: CGRect(x: 0, y: 0, width: 30, height: 12), traits: .staticText)
        #expect(rules(audit([text]), for: "t").isEmpty)
    }

    @Test("ラベルに種類の言葉があれば警告", arguments: ["送信ボタン", "Close button", "btn"])
    func labelContainingTrait(label: String) {
        let button = AXNode(id: "b", label: label, frame: CGRect(x: 0, y: 0, width: 60, height: 60), traits: .button)
        #expect(rules(audit([button]), for: "b").contains(.labelContainsTrait))
    }

    @Test("画像の名前らしいラベル", arguments: ["ic_settings", "icon-close.png", "btnBack", "logo.pdf"])
    func fileNameLikeLabels(label: String) {
        #expect(AuditEngine.looksLikeFileName(label))
    }

    @Test("普通のラベルは画像の名前ではない", arguments: ["設定", "Close", "Wi-Fi", "iPhone 18 Pro"])
    func ordinaryLabels(label: String) {
        #expect(!AuditEngine.looksLikeFileName(label))
    }

    @Test("同じラベルのボタンが二つあれば参考")
    func duplicateLabels() {
        let first = AXNode(id: "1", label: "削除", frame: CGRect(x: 0, y: 0, width: 60, height: 60), traits: .button)
        let second = AXNode(id: "2", label: "削除", frame: CGRect(x: 0, y: 100, width: 60, height: 60), traits: .button)
        let issues = audit([first, second]).filter { $0.rule == .duplicateLabel }
        #expect(issues.count == 2)
        #expect(issues.allSatisfy { $0.severity == .info })
    }

    @Test("値の無い調整可能な要素は警告")
    func adjustableWithoutValue() {
        let slider = AXNode(id: "v", label: "音量", frame: CGRect(x: 0, y: 0, width: 200, height: 44), traits: .adjustable)
        #expect(rules(audit([slider]), for: "v").contains(.adjustableWithoutValue))
    }

    @Test("ヒットテストで別の要素に当たれば警告")
    func hitTestMismatch() {
        let first = AXNode(id: "1", label: "A", frame: CGRect(x: 0, y: 0, width: 60, height: 60), traits: .button)
        let second = AXNode(id: "2", label: "B", frame: CGRect(x: 0, y: 100, width: 60, height: 60), traits: .button)
        let issues = audit([first, second], hits: ["1": "2", "2": "2"])
        #expect(rules(issues, for: "1").contains(.notHitTestable))
        #expect(!rules(issues, for: "2").contains(.notHitTestable))
    }

    @Test("祖先に当たるのは問題にしない")
    func hitTestAncestorIsFine() {
        let child = AXNode(id: "c", label: "A", frame: CGRect(x: 0, y: 0, width: 60, height: 60), traits: .button)
        let group = AXNode(id: "g", frame: CGRect(x: 0, y: 0, width: 100, height: 100), children: [child])
        #expect(!rules(audit([group], hits: ["c": "g"]), for: "c").contains(.notHitTestable))
    }

    @Test("見出しが無い長い画面は参考")
    func noHeadings() {
        let items = (0..<9).map { AXNode(id: "\($0)", label: "項目\($0)", frame: CGRect(x: 0, y: CGFloat($0) * 50, width: 300, height: 44)) }
        #expect(audit(items).contains { $0.rule == .noHeadings })
    }

    @Test("重い順に並ぶ")
    func sortsBySeverity() {
        let missing = AXNode(id: "m", frame: CGRect(x: 0, y: 500, width: 60, height: 60), traits: .button)
        let small = AXNode(id: "s", label: "星", frame: CGRect(x: 0, y: 0, width: 20, height: 20), traits: .button)
        let issues = audit([small, missing])
        #expect(issues.first?.rule == .missingLabel)
    }
}
