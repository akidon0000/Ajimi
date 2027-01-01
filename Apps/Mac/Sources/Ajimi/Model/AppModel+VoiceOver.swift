import AXSimCore
import Foundation

/// シミュレーターの中の本物の VoiceOver。入れると、その読み上げとカーソルを実機と同じように確かめられる。
extension AppModel {
    func setSimulatorVoiceOver(_ enabled: Bool) async {
        guard let device = selectedDevice else { return }
        do {
            try await simctl.setVoiceOverEnabled(udid: device.udid, enabled)
            isSimulatorVoiceOverOn = try await simctl.isVoiceOverEnabled(udid: device.udid)
            lastRealVoiceOverFocusID = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        try? await Task.sleep(for: .seconds(1))
        await refresh()
    }

    /// 本物の VoiceOver のカーソルがいる要素。
    var realVoiceOverNode: AXNode? {
        guard let snapshot else { return nil }
        return stops.first(where: snapshot.isAssistiveFocused)
    }
}
