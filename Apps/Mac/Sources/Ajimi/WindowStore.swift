import Observation
import SwiftUI

/// メニューの操作を送る先（前面の窓）
@MainActor @Observable
final class WindowStore {
    var front: PaneGroup?
}

extension EnvironmentValues {
    /// 指定した端末を、新しい窓で開く
    @Entry var openSimulatorWindow: @MainActor (String) -> Void = { _ in }
}
