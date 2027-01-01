import AppKit
import AVFoundation
import AXSimCore
import CoreImage
import Observation

/// シミュレーターのカメラに流す映像のもと。サンプル動画か選んだ動画のループ、Mac のカメラ、3D の部屋のどれか。
@MainActor
@Observable
final class CameraFeed: NSObject {
    /// 映像のもとは 1 つだけ（共有メモリが 1 つなので）。並べたどの画面からでも同じものを使う。
    static let shared = CameraFeed()

    enum Source: Hashable {
        case off
        case sampleVideo
        case video(URL)
        case mac
        case room

        var isOn: Bool { self != .off }

        /// UserDefaults に残す文字。
        var stored: String {
            switch self {
            case .off: "off"
            case .sampleVideo: "sample"
            case .mac: "mac"
            case .room: "room"
            case .video(let url): "video:" + url.path
            }
        }

        init?(stored: String) {
            switch stored {
            case "off": self = .off
            case "sample": self = .sampleVideo
            case "mac": self = .mac
            case "room": self = .room
            default:
                guard stored.hasPrefix("video:") else { return nil }
                self = .video(URL(fileURLWithPath: String(stored.dropFirst(6))))
            }
        }
    }

    private static let sourceKey = "cameraSource"
    /// 使い始めたあと、アプリがカメラを使わなくなってから、Mac のカメラを止めるまでの秒数。
    static let macIdleSeconds = 3.0

    private(set) var source = Source.off
    private(set) var errorMessage: String?
    let room = RoomScene()

    /// この Mac で使えるカメラ。無い Mac（Mac mini など）では空で、「Mac のカメラ」は選べない。
    var macCameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
    }

    @ObservationIgnored let pusher = FramePusher()
    /// Mac のカメラのスレッドから使う。`pusher` は中で鍵を取るので、どのスレッドからでも書ける。
    @ObservationIgnored private nonisolated(unsafe) var pusherForCapture: FramePusher?
    @ObservationIgnored var timer: Timer?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var loopObserver: NSObjectProtocol?
    @ObservationIgnored var macSession: AVCaptureSession?
    @ObservationIgnored let macQueue = DispatchQueue(label: "dev.akidon0000.ajimi.camera")

    var isAvailable: Bool { pusher != nil }

    override init() {
        super.init()
        pusherForCapture = pusher
    }

    @ObservationIgnored var didRestore = false
    @ObservationIgnored var lastMacUseAt = Date.distantPast
    @ObservationIgnored var isStartingMac = false
    /// Mac のカメラがいま動いているか（アプリが使っている間だけ動く）。
    var isMacCameraRunning = false

    /// 前回選んだもと。何も選んでいなければ「なし」。
    private var savedSource: Source {
        if let stored = UserDefaults.standard.string(forKey: Self.sourceKey), let source = Source(stored: stored) {
            return source
        }
        return .off
    }

    func persist() {
        UserDefaults.standard.set(source.stored, forKey: Self.sourceKey)
    }

    /// アプリを起動したあと、最初の 1 回だけ、前回のもと（選んでいなければ「なし」）にする。
    func restoreIfNeeded() async {
        guard !didRestore else { return }
        didRestore = true
        await use(savedSource)
    }

    /// 流すもとを切り替える。`.off` で止める。
    func use(_ newSource: Source) async {
        stopCurrent()
        errorMessage = nil
        source = newSource
        guard let pusher else {
            errorMessage = String(localized: "Could not create the shared camera file.")
            source = .off
            return
        }
        switch newSource {
        case .off:
            pusher.isActive = false
        case .sampleVideo:
            do {
                try await startVideo(url: SampleVideo.url())
            } catch {
                fail(error)
            }
        case .video(let url):
            startVideo(url: url)
        case .mac:
            armMac()
        case .room:
            startRoom()
        }
    }

    /// アプリを閉じるとき。映像を出すのをやめる（差し込んだ dylib は、元のカメラの動きに戻る）。
    func shutdown() {
        stopCurrent()
        source = .off
        pusher?.isActive = false
    }

    func fail(_ error: Error) {
        errorMessage = error.localizedDescription
        source = .off
        pusher?.isActive = false
    }

    private func stopCurrent() {
        timer?.invalidate()
        timer = nil
        player?.pause()
        player = nil
        videoOutput = nil
        if let loopObserver {
            NotificationCenter.default.removeObserver(loopObserver)
        }
        loopObserver = nil
        macSession?.stopRunning()
        macSession = nil
        isMacCameraRunning = false
    }

    // MARK: 動画（ループ）

    private func startVideo(url: URL) {
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        loopObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
        self.player = player
        videoOutput = output
        player.play()
        pusher?.isActive = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pumpVideo() }
        }
    }

    private func pumpVideo() {
        guard let player, let videoOutput else { return }
        let time = player.currentTime()
        guard videoOutput.hasNewPixelBuffer(forItemTime: time),
              let pixels = videoOutput.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        pusher?.push(CIImage(cvPixelBuffer: pixels))
    }

    // MARK: 3D の部屋

    private func startRoom() {
        pusher?.isActive = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let image = self.room.render(at: CACurrentMediaTime()) else { return }
                self.pusher?.push(image)
            }
        }
    }

    enum CameraError: LocalizedError {
        case noMacCamera
        case denied

        var errorDescription: String? {
            switch self {
            case .noMacCamera: String(localized: "This Mac has no camera. Connect a camera or an iPhone (Continuity Camera), or choose another source.")
            case .denied: String(localized: "Ajimi is not allowed to use the camera. Allow it in System Settings › Privacy & Security › Camera.")
            }
        }
    }
}

extension CameraFeed: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        pusherForCapture?.push(image)
    }
}
