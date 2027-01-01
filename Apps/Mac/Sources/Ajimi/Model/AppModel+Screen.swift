import AXSimCore
import CoreGraphics

/// 映す画面の選び直し。iPhone Duo のように画面が複数ある端末では、ツリーと同じ画面を映す。
extension AppModel {
    /// 映している画面の形。
    var display: DeviceProfile.Display? {
        guard let profile else { return nil }
        return stream.flatMap { profile.display(pixelSize: $0.pixelSize) } ?? profile.displays.first
    }

    func attach(_ newStream: ScreenStream) {
        stream?.stop()
        stream = newStream
        newStream.start { [weak self] in
            Task { @MainActor in self?.frameDidChange() }
        }
        frameSignal.fire()
    }

    /// ツリーの画面と映している画面の形が違えば、形の合う画面に切り替える（開閉で変わる）。
    func reselectScreenIfNeeded(for screenSize: CGSize) {
        guard let session, let stream, stream.needsReselect(for: screenSize) else { return }
        if let replacement = try? ScreenStream(session: session, pointSize: screenSize) {
            attach(replacement)
        }
    }
}
