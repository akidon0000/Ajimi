import AXSimCore
import Foundation

/// 折りたためる端末（iPhone Duo）の開閉。
extension AppModel {
    var isFoldable: Bool {
        profile?.isFoldable == true
    }

    /// 開閉の途中の姿を描くか。開ききった、閉じきったあとも、端末が画面を切り替えるまでは続ける。
    var showsFold: Bool {
        guard isFoldable, standby != nil, let isInner = display?.isSideways else { return false }
        return hingeAngle != (isInner ? 180 : 0)
    }

    func setHinge(_ degrees: Double) {
        inputMirror?(.hinge(degrees))
        applyHinge(degrees)
    }

    /// 端末へは、間を空けて送る。急に飛んだ角度では iOS が画面を切り替えないので、手で動かす速さに抑えて追いかける。
    func applyHinge(_ degrees: Double) {
        guard isFoldable, touch != nil else { return }
        // 端の近くは、開ききった、閉じきったことにする
        hingeAngle = degrees < 3 ? 0 : (degrees > 177 ? 180 : degrees)
        hingeMovedAt = Date()
        guard hingeSending == nil else { return }
        hingeSending = Task { [weak self] in
            while let self, !Task.isCancelled, self.hingeSent != self.hingeAngle {
                let step = 12.0
                let angle = self.hingeSent + min(max(self.hingeAngle - self.hingeSent, -step), step)
                self.report { try self.touch?.setHinge(degrees: angle) }
                self.hingeSent = angle
                try? await Task.sleep(for: .milliseconds(33))
            }
            self?.hingeSending = nil
        }
    }

    /// ボタンで開閉するとき。手で動かすように、初めと終わりをゆっくりにする。
    func swingHinge(to target: Double) {
        hingeSwing?.cancel()
        let start = hingeAngle
        let duration = 0.3 + 0.6 * abs(target - start) / 180
        let began = Date()
        hingeSwing = Task { [weak self] in
            while !Task.isCancelled {
                let time = min(Date().timeIntervalSince(began) / duration, 1)
                self?.setHinge(time == 1 ? target : start + (target - start) * time * time * (3 - 2 * time))
                if time == 1 { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// つないだときと、Device Hub などで開閉されたとき、映っている画面に角度を合わせる。
    func matchHingeToDisplay() {
        guard isFoldable, let isInner = display?.isSideways, Date().timeIntervalSince(hingeMovedAt) > 3 else { return }
        hingeAngle = isInner ? 180 : 0
        hingeSent = hingeAngle
    }
}
