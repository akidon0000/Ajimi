@testable import AXSimCore
import CoreGraphics
import Testing

struct DynamicTypeCheckTests {
    private func text(_ id: String, _ label: String, _ frame: CGRect) -> AXNode {
        AXNode(id: id, role: "AXStaticText", label: label, frame: frame, traits: .staticText)
    }

    private func snapshot(_ nodes: [AXNode]) -> AXSnapshot {
        AXSnapshot(root: AXNode(id: "app", frame: CGRect(x: 0, y: 0, width: 400, height: 800), children: nodes))
    }

    private func rules(_ issues: [AuditIssue], for id: String) -> Set<AuditIssue.Rule> {
        Set(issues.filter { $0.elementID == id }.map(\.rule))
    }

    @Test("大きくなる文字は問題にしない")
    func scalingTextIsFine() {
        let before = snapshot([text("a", "本文", CGRect(x: 16, y: 100, width: 100, height: 20))])
        let after = snapshot([text("a2", "本文", CGRect(x: 16, y: 100, width: 200, height: 48))])
        #expect(DynamicTypeCheck.compare(baseline: before, enlarged: after, language: .japanese).isEmpty)
    }

    @Test("高さが変わらない文字は対応していない")
    func fixedSizeText() {
        let before = snapshot([text("a", "固定", CGRect(x: 16, y: 100, width: 100, height: 20))])
        let after = snapshot([text("a2", "固定", CGRect(x: 16, y: 300, width: 100, height: 20))])
        let issues = DynamicTypeCheck.compare(baseline: before, enlarged: after, language: .japanese)
        #expect(rules(issues, for: "a") == [.dynamicTypeUnsupported])
    }

    @Test("画面の右にはみ出す文字")
    func clippedText() {
        let before = snapshot([text("a", "長い", CGRect(x: 16, y: 100, width: 300, height: 20))])
        let after = snapshot([text("a2", "長い", CGRect(x: 16, y: 100, width: 600, height: 48))])
        #expect(rules(DynamicTypeCheck.compare(baseline: before, enlarged: after, language: .japanese), for: "a") == [.textClippedAtLargeSize])
    }

    @Test("大きな文字で重なる文字は両方に印を付ける")
    func overlappingText() {
        let before = snapshot([
            text("a", "上", CGRect(x: 16, y: 100, width: 100, height: 20)),
            text("b", "下", CGRect(x: 16, y: 124, width: 100, height: 20))
        ])
        let after = snapshot([
            text("a2", "上", CGRect(x: 16, y: 100, width: 200, height: 48)),
            text("b2", "下", CGRect(x: 16, y: 124, width: 200, height: 48))
        ])
        let issues = DynamicTypeCheck.compare(baseline: before, enlarged: after, language: .japanese)
        #expect(rules(issues, for: "a") == [.textOverlapsAtLargeSize])
        #expect(rules(issues, for: "b") == [.textOverlapsAtLargeSize])
    }

    @Test("同じラベルは出てくる順に対応させる")
    func matchesInOrder() {
        let first = text("1", "削除", .zero)
        let second = text("2", "削除", .zero)
        let pairs = DynamicTypeCheck.match([first, second], [text("x", "削除", .zero), text("y", "削除", .zero)])
        #expect(pairs.map { "\($0.0.id)>\($0.1.id)" } == ["1>x", "2>y"])
    }

    @Test("画像のボタンは対象にしない")
    func ignoresImageButtons() {
        let icon = AXNode(id: "i", role: "AXButton", label: "設定", frame: CGRect(x: 0, y: 0, width: 44, height: 44), traits: .button)
        #expect(!DynamicTypeCheck.isScalableText(icon))
    }
}
