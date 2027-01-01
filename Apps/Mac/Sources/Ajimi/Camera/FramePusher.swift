import AXSimCore
import CoreImage
import CoreVideo

/// 映像のもとが作った絵を、共有メモリの大きさ（縦向き）にそろえて書く。どのもとからも、どのスレッドからでも呼べる。
final class FramePusher: @unchecked Sendable {
    private let file: CameraFrameFile
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private var buffer: CVPixelBuffer?
    private let lock = NSLock()

    init?() {
        guard let file = CameraFrameFile() else { return nil }
        self.file = file
    }

    var isActive: Bool {
        get { file.isActive }
        set { file.isActive = newValue }
    }

    /// 縦向きの枠いっぱいに、はみ出す分を切って合わせる。
    func push(_ image: CIImage) {
        lock.lock()
        defer { lock.unlock() }
        let width = CGFloat(CameraFrameFile.width)
        let height = CGFloat(CameraFrameFile.height)
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return }
        let scale = max(width / extent.width, height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let offsetX = (width - scaled.extent.width) / 2 - scaled.extent.minX
        let offsetY = (height - scaled.extent.height) / 2 - scaled.extent.minY
        let fitted = scaled.transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

        if buffer == nil {
            CVPixelBufferCreate(
                kCFAllocatorDefault, CameraFrameFile.width, CameraFrameFile.height, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
            )
        }
        guard let buffer else { return }
        context.render(fitted, to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: CGColorSpaceCreateDeviceRGB())
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            file.write(base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        }
    }
}
