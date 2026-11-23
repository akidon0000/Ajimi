import CoreGraphics
import Foundation
import ImageIO
import SimBridge
import UniformTypeIdentifiers

/// 端末の画面を JPEG にして流す（ADR 0005）。
/// 更新が続いても 1 枚ずつ・上限のフレームレートで送り、送れなかった更新はあとで 1 枚にまとめる。
final class FrameStream {
    struct Options {
        var maxLongSide = 1280
        var quality = 0.6
        var fps = 30
    }

    private let framebuffer: AXSBFramebuffer
    private let options: Options
    private let onScreen: (Int, Int) -> Void
    private let onFrame: (Data) -> Void
    private let onVideo: (H264Frame) -> Void
    private var encoder: H264Encoder?
    private var videoEnabled = false
    private var lastVideoAt = Date.distantPast
    private var videoPending = false
    private var keepaliveScheduled = false
    /// 画面が止まっていても、このくらいの間隔で今の画面をキーフレームにして出す（取りこぼしからの回復）
    private let keyframeInterval: TimeInterval = 2
    private let queue = DispatchQueue(label: "session.frames")

    private var lastFrameAt = Date.distantPast
    private var pending = false
    private var lastSize = CGSize.zero
    private var running = false

    init(device: AXSBDevice, options: Options, onScreen: @escaping (Int, Int) -> Void, onFrame: @escaping (Data) -> Void, onVideo: @escaping (H264Frame) -> Void) throws {
        framebuffer = try AXSBFramebuffer(device: device, pointSize: Self.screenPointSize(of: device))
        self.options = options
        self.onScreen = onScreen
        self.onFrame = onFrame
        self.onVideo = onVideo
    }

    /// アクセシビリティのツリーの根の大きさ（端末のポイント単位）。
    /// iPhone Duo のように画面が複数ある端末で、いま使われている画面を形から選ぶのに使う。
    /// 取れなければ 0（そのときはいちばん大きい画面になる）。
    private static func screenPointSize(of device: AXSBDevice) -> CGSize {
        let client = AXSBAccessibilityClient(device: device)
        guard let tree = try? client.snapshot(withMaxDepth: 1),
              let frame = tree["frame"] as? [NSNumber], frame.count == 4 else { return .zero }
        let size = CGSize(width: frame[2].doubleValue, height: frame[3].doubleValue)
        FileHandle.standardError.write(Data("sim-agent: アクセシビリティの画面 \(size.width)x\(size.height)\n".utf8))
        return size
    }

    func start() {
        queue.sync { running = true }
        framebuffer.frameHandler = { [weak self] in
            self?.queue.async {
                self?.encodeVideo()
                self?.pump()
            }
        }
        framebuffer.start()
        queue.async { [weak self] in self?.pump(force: true) }
    }

    func stop() {
        queue.sync { running = false }
        framebuffer.frameHandler = nil
        framebuffer.stop()
        queue.sync {
            encoder?.invalidate()
            encoder = nil
        }
    }

    /// WebRTC の閲覧者がいる間だけ H.264 を出す（ADR 0020）。入るときは、すぐキーフレームを 1 枚出す。
    func setVideo(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            videoEnabled = enabled
            if enabled {
                if encoder == nil { encoder = H264Encoder(maxLongSide: options.maxLongSide, onFrame: onVideo) }
                encoder?.requestKeyframe()
                encodeVideo(force: true)
            } else {
                encoder?.invalidate()
                encoder = nil
            }
        }
    }

    /// 次のフレームをキーフレームにして、止まっている画面でも、今の画面を 1 枚出す。
    func requestKeyframe() {
        queue.async { [weak self] in
            guard let self, videoEnabled else { return }
            encoder?.requestKeyframe()
            encodeVideo(force: true)
        }
    }

    private func encodeVideo(force: Bool = false) {
        guard running, videoEnabled, let encoder, let surface = framebuffer.surface else { return }
        let now = Date()
        let wait = 0.9 / Double(options.fps) - now.timeIntervalSince(lastVideoAt)
        if !force, wait > 0 {
            // 間引いた更新は捨てずに、1 枚にまとめてあとで出す（アニメーションの最後の更新が映像に残らないのを防ぐ）
            guard !videoPending else { return }
            videoPending = true
            queue.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.videoPending = false
                self?.encodeVideo()
            }
            return
        }
        lastVideoAt = now
        encoder.encode(surface: surface)
        scheduleKeepalive()
    }

    /// 更新が無いまま keyframeInterval 経ったら、今の画面をもう 1 回出す（キーフレームは encoder が同じ間隔で付ける）。
    /// タイマーは 1 つだけ。更新が続いている間は、残りの時間で張り直す。
    private func scheduleKeepalive() {
        guard !keepaliveScheduled else { return }
        keepaliveScheduled = true
        queue.asyncAfter(deadline: .now() + keyframeInterval) { [weak self] in
            guard let self else { return }
            keepaliveScheduled = false
            guard videoEnabled, running else { return }
            if Date().timeIntervalSince(lastVideoAt) >= keyframeInterval - 0.05 {
                encodeVideo(force: true)
            } else {
                scheduleKeepalive()
            }
        }
    }

    private func pump(force: Bool = false) {
        guard running else { return }
        let wait = 1.0 / Double(options.fps) - Date().timeIntervalSince(lastFrameAt)
        if wait > 0, !force {
            guard !pending else { return }
            pending = true
            queue.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.pending = false
                self?.pump()
            }
            return
        }
        guard let image = framebuffer.copyImage() else { return }
        lastFrameAt = Date()
        let size = CGSize(width: image.width, height: image.height)
        if size != lastSize {
            lastSize = size
            onScreen(image.width, image.height)
        }
        if let data = Self.jpeg(image, maxLongSide: options.maxLongSide, quality: options.quality) {
            onFrame(data)
        }
    }

    static func jpeg(_ image: CGImage, maxLongSide: Int, quality: Double) -> Data? {
        let long = max(image.width, image.height)
        var output = image
        if long > maxLongSide {
            let scale = Double(maxLongSide) / Double(long)
            let width = Int(Double(image.width) * scale)
            let height = Int(Double(image.height) * scale)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = context.makeImage() else { return nil }
            output = scaled
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
