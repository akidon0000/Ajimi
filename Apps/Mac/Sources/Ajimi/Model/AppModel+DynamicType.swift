import AXSimCore
import Foundation

/// 文字を大きくして崩れを確かめる。確かめている間はツリーの自動の取り直しを止める。
extension AppModel {
    func checkDynamicType(size: ContentSizeCategory) async {
        guard let session, !isCheckingDynamicType else { return }
        isCheckingDynamicType = true
        defer { isCheckingDynamicType = false }
        do {
            dynamicTypeIssues = try await DynamicTypeCheck.run(session: session, size: size, simctl: simctl, language: language)
        } catch {
            errorMessage = error.localizedDescription
        }
        // 文字サイズを戻したあとの画面を取り直す
        try? await Task.sleep(for: .seconds(1))
        isCheckingDynamicType = false
        await refresh()
    }
}
