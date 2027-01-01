import AXSimCore
import CoreGraphics

/// 映す画面の選び方。iPhone Duo のように画面が複数ある端末では、いま描かれているほうを映す。
extension AppModel {
    /// 映している画面の形。
    var display: DeviceProfile.Display? {
        guard let profile else { return nil }
        return stream.flatMap { profile.display(pixelSize: $0.pixelSize) } ?? profile.displays.first
    }

    /// simctl で撮る画面の番号。画面が 1 つの端末では要らない。
    var captureDisplay: Int? {
        profile?.isFoldable == true ? display?.screenID : nil
    }

    func attachScreens(session: SimulatorSession) throws {
        guard let profile, profile.isFoldable else {
            attach(try ScreenStream(session: session))
            return
        }
        let streams = try profile.displays.map { try ScreenStream(session: session, pointSize: $0.nativePointSize, isSideways: $0.isSideways) }
        for stream in streams {
            stream.start { [weak self, weak stream] in
                Task { @MainActor in
                    guard let self, let stream else { return }
                    if stream === self.stream {
                        self.frameDidChange()
                    }
                    self.foldSignal.fire()
                    self.chooseDisplaySoon()
                }
            }
        }
        standby = streams[1]
        stream = streams[0]
        hingeMovedAt = .distantPast
        chooseDisplay()
        matchHingeToDisplay()
    }

    private func attach(_ newStream: ScreenStream) {
        stream?.stop()
        stream = newStream
        newStream.start { [weak self] in
            Task { @MainActor in self?.frameDidChange() }
        }
        frameSignal.fire()
    }

    /// 開閉の途中は両方の画面が続けて変わるので、少しまとめてから見る。
    private func chooseDisplaySoon() {
        guard displayCheck == nil else { return }
        displayCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            self.displayCheck = nil
            self.chooseDisplay()
        }
    }

    /// 映している画面が消えて、もう片方に描かれていたら、そちらに替える。
    private func chooseDisplay() {
        guard let current = stream, let other = standby else { return }
        if current.isBlank, !other.isBlank {
            stream = other
            standby = current
            // 前の画面のツリーは、形も座標も違う
            snapshot = nil
            order = nil
            issues = []
        }
        session?.sidewaysScreen = display?.sidewaysScreen
        if let display {
            touch?.target(screenID: display.screenID, isSideways: display.isSideways)
        }
        if stream !== current {
            matchHingeToDisplay()
            frameDidChange()
        }
    }

    /// ツリーの画面と映している画面の形が違えば、形の合う画面に切り替える。機種の形が分からないときに使う。
    func reselectScreenIfNeeded(for screenSize: CGSize) {
        guard profile?.isFoldable != true, let session, let stream, stream.needsReselect(for: screenSize) else { return }
        if let replacement = try? ScreenStream(session: session, pointSize: screenSize) {
            attach(replacement)
        }
    }
}
