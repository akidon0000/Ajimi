import AppKit
import AVFoundation
import CoreVideo

/// 同梱のサンプル動画。画像のファイルは持たず、初回に縦向きの動画を 1 本書き出して使い回す。
/// 色の帯と、動く丸、経過の秒数。カメラの映像として流したとき、動いていること・向き・端が分かるようにしてある。
enum SampleVideo {
    static let size = CGSize(width: 720, height: 1280)
    static let fps = 30
    static let seconds = 8

    static func url() async throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches.appendingPathComponent("dev.akidon0000.ajimi", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("sample-camera-v1.mp4")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        try await write(to: url)
        return url
    }

    private static func write(to url: URL) async throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent("sample-camera.tmp.mp4")
        try? FileManager.default.removeItem(at: temporary)
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let total = fps * seconds
        for frame in 0..<total {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pixels: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels)
            guard let pixels else { break }
            draw(frame: frame, total: total, into: pixels)
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    private static func draw(frame: Int, total: Int, into pixels: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        let width = size.width
        let height = size.height
        let phase = Double(frame) / Double(total)

        // 縦のグラデーション
        let colors = [
            CGColor(red: 0.10 + 0.2 * phase, green: 0.20, blue: 0.55, alpha: 1),
            CGColor(red: 0.85, green: 0.35 + 0.3 * phase, blue: 0.30, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: .zero, options: [])
        }
        // 上端の色の帯（向きと端が分かる）
        let bars: [CGColor] = [.white, CGColor(red: 1, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 1, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 1, green: 0, blue: 1, alpha: 1), CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1)]
        let barWidth = width / CGFloat(bars.count)
        for (index, color) in bars.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: CGFloat(index) * barWidth, y: height - 140, width: barWidth, height: 140))
        }
        // 動く丸
        let angle = phase * 2 * .pi
        let center = CGPoint(x: width / 2 + cos(angle) * 220, y: height / 2 + sin(angle * 2) * 260)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        context.fillEllipse(in: CGRect(x: center.x - 90, y: center.y - 90, width: 180, height: 180))
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.6))
        context.setLineWidth(6)
        context.strokeEllipse(in: CGRect(x: center.x - 90, y: center.y - 90, width: 180, height: 180))
        // 経過の秒数
        let text = String(format: "Ajimi Camera  %.1fs", Double(frame) / Double(fps))
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        (text as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 40, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        NSGraphicsContext.restoreGraphicsState()
    }
}
