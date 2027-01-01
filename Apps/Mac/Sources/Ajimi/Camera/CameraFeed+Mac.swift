import AVFoundation
import AXSimCore

/// Mac のカメラ。シミュレーターの中のアプリがカメラを使っている間だけ動かす。
extension CameraFeed {
    /// 「Mac のカメラ」を待ち受けにする。Mac のカメラは、シミュレーターの中のアプリがカメラを使っている間だけ動かす
    /// （差し込んだ dylib が、使っている間、目印を書く）。アプリを閉じたら、少し待って止める。
    func armMac() {
        guard !macCameras.isEmpty || AVCaptureDevice.default(for: .video) != nil else {
            fail(CameraError.noMacCamera)
            return
        }
        CameraUseFile.reset()
        pusher?.isActive = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkMacUsage() }
        }
    }

    func checkMacUsage() {
        let inUse = (CameraUseFile.age() ?? .infinity) < 1.5
        if inUse {
            lastMacUseAt = Date()
            if macSession == nil, !isStartingMac {
                isStartingMac = true
                Task {
                    await startMacSession()
                    isStartingMac = false
                }
            }
        } else if macSession != nil, Date().timeIntervalSince(lastMacUseAt) > Self.macIdleSeconds {
            macSession?.stopRunning()
            macSession = nil
            isMacCameraRunning = false
        }
    }

    func startMacSession() async {
        guard let device = macCameras.first ?? AVCaptureDevice.default(for: .video) else {
            fail(CameraError.noMacCamera)
            return
        }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard granted else {
            fail(CameraError.denied)
            return
        }
        // 待っている間に、もとが切り替わっていたら始めない
        guard source == .mac else { return }
        do {
            let session = AVCaptureSession()
            session.beginConfiguration()
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw CameraError.noMacCamera }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: macQueue)
            guard session.canAddOutput(output) else { throw CameraError.noMacCamera }
            session.addOutput(output)
            session.commitConfiguration()
            macSession = session
            isMacCameraRunning = true
            session.startRunning()
        } catch {
            fail(error)
        }
    }
}
