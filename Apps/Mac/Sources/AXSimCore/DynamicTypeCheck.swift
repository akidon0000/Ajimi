import CoreGraphics
import Foundation

/// 文字を大きくしたときの崩れを調べる。Accessibility Inspector の監査の「Dynamic Type」「Clipped Text」にあたる。
///
/// 今の文字サイズと大きな文字サイズでツリーを取り、同じ文字の要素を突き合わせて比べる。
/// - 高さが変わらない文字は、Dynamic Type に対応していない（固定のフォントサイズ）とみなす。
/// - 大きな文字で画面の左右にはみ出す文字は、切れて読めない。
/// - 大きな文字で重なる文字は、読みにくい。
public enum DynamicTypeCheck {
    /// 高さがこの倍率に満たなければ「大きくならない」とみなす。標準から AX3 で、本文はおよそ 2 倍になる。
    static let minimumGrowth: CGFloat = 1.15

    public static func compare(baseline: AXSnapshot, enlarged: AXSnapshot, language: OutputLanguage = .preferred) -> [AuditIssue] {
        let baselineTexts = VoiceOverOrder(snapshot: baseline).stops.filter(isScalableText)
        let enlargedTexts = VoiceOverOrder(snapshot: enlarged).stops.filter(isScalableText)
        let pairs = match(baselineTexts, enlargedTexts)
        var issues = [AuditIssue]()

        for (before, after) in pairs where before.frame.height > 0 {
            let growth = after.frame.height / before.frame.height
            // 何行にもわたる大きな枠は、折り返しが変わるだけで高さが変わらないことがあるので見ない
            if growth < minimumGrowth, before.frame.height < 60 {
                var issue = AuditEngine.makeIssue(.dynamicTypeUnsupported, .warning, before, language)
                issue.detail = String(format: "%@ (%.0fpt → %.0fpt)", issue.detail, before.frame.height, after.frame.height)
                issues.append(issue)
            }
            let width = enlarged.screenSize.width
            if width > 0, after.frame.minX < -2 || after.frame.maxX > width + 2 {
                issues.append(AuditEngine.makeIssue(.textClippedAtLargeSize, .warning, before, language))
            }
        }

        let enlargedToBaseline = Dictionary(pairs.map { ($0.1.id, $0.0) }, uniquingKeysWith: { first, _ in first })
        for (first, second) in overlappingPairs(enlargedTexts) {
            for node in [first, second] {
                guard let original = enlargedToBaseline[node.id] else { continue }
                issues.append(AuditEngine.makeIssue(.textOverlapsAtLargeSize, .warning, original, language))
            }
        }
        // 同じ要素に同じ規則が重なったら 1 件にする
        var seen = Set<String>()
        return issues.filter { seen.insert($0.id).inserted }
    }

    /// Dynamic Type で大きくなるはずの文字の要素。画像だけのボタンやテキスト欄は除く。
    static func isScalableText(_ node: AXNode) -> Bool {
        AuditEngine.isTextLike(node) || (node.traits.contains(.link) && SpeechComposer.trimmed(node.label) != nil)
    }

    /// ラベルと役割が同じ要素を、出てくる順に対応させる。
    static func match(_ before: [AXNode], _ after: [AXNode]) -> [(AXNode, AXNode)] {
        var pool = Dictionary(grouping: after, by: key)
        var pairs = [(AXNode, AXNode)]()
        for node in before {
            let nodeKey = key(node)
            guard var candidates = pool[nodeKey], !candidates.isEmpty else { continue }
            pairs.append((node, candidates.removeFirst()))
            pool[nodeKey] = candidates
        }
        return pairs
    }

    static func key(_ node: AXNode) -> String {
        "\(node.role ?? "")|\(node.label ?? "")|\(node.identifier ?? "")"
    }

    /// 重なりが小さい方の面積の 30% を超える組。
    static func overlappingPairs(_ nodes: [AXNode]) -> [(AXNode, AXNode)] {
        var result = [(AXNode, AXNode)]()
        for (index, first) in nodes.enumerated() {
            for second in nodes.dropFirst(index + 1) {
                let overlap = first.frame.intersection(second.frame)
                guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
                let smaller = min(first.frame.width * first.frame.height, second.frame.width * second.frame.height)
                if smaller > 0, overlap.width * overlap.height / smaller > 0.3 {
                    result.append((first, second))
                }
            }
        }
        return result
    }

    /// 文字サイズを変えてツリーを取り、元に戻してから比べる。
    public static func run(
        session: SimulatorSession,
        size: ContentSizeCategory = .accessibilityExtraLarge,
        simctl: Simctl = Simctl(),
        language: OutputLanguage = .preferred
    ) async throws -> [AuditIssue] {
        let udid = session.device.udid
        let original = try await simctl.contentSize(udid: udid) ?? .large
        let baseline = try await session.snapshotRecovering(simctl: simctl)
        try await simctl.setContentSize(udid: udid, size)
        do {
            // アプリが組み直すのを待つ
            try await Task.sleep(for: .seconds(1.5))
            let enlarged = try await session.snapshotRecovering(simctl: simctl)
            try await simctl.setContentSize(udid: udid, original)
            return compare(baseline: baseline, enlarged: enlarged, language: language)
        } catch {
            try? await simctl.setContentSize(udid: udid, original)
            throw error
        }
    }
}
