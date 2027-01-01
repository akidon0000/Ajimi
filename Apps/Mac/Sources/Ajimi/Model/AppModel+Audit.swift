import AXSimCore
import Foundation

/// 監査の実行と結果。
extension AppModel {
    func runAudit(deep: Bool) async {
        guard let session, let snapshot, !isAuditing else { return }
        isAuditing = true
        defer { isAuditing = false }
        let stream = stream
        let language = language
        let issues = await Task.detached {
            let image = stream?.copyImage()
            let hits = deep ? session.hitTest(stops: VoiceOverOrder(snapshot: snapshot).stops) : nil
            return AuditEngine.run(AuditInput(snapshot: snapshot, screenImage: image, hitTestResults: hits, language: language))
        }.value
        // 監査の間に画面が変わっていたら、古い結果は捨てない（次の更新で上書きされる）
        self.issues = issues
    }

    /// 自動の監査と、文字を大きくして確かめた結果を合わせたもの。
    var allIssues: [AuditIssue] {
        guard let snapshot else { return issues }
        let ids = Set(snapshot.allNodes.map(\.id))
        return (issues + dynamicTypeIssues.filter { $0.elementID.map(ids.contains) ?? false })
            .sorted { $0.severity < $1.severity }
    }

    func issues(for nodeID: String) -> [AuditIssue] {
        allIssues.filter { $0.elementID == nodeID }
    }
}
