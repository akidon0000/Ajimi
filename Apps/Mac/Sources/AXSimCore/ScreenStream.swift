import AXSimBridge
import CoreGraphics
import Foundation
import IOSurface

/// シミュレーターの画面の更新を追う。アプリの表示に使う。
public final class ScreenStream: @unchecked Sendable {
    private let framebuffer: AXSBFramebuffer

    /// 表示している画面の形（ポイント）。画面が複数ある端末で、どの画面を映すかを決めるのに使う。
    public let pointSize: CGSize

    /// 横倒しに描かれる画面か。
    public let isSideways: Bool

    public init(session: SimulatorSession, pointSize: CGSize = .zero, isSideways: Bool = false) throws {
        framebuffer = try session.makeFramebuffer(pointSize: pointSize)
        self.pointSize = pointSize
        self.isSideways = isSideways
    }

    /// 何も描かれていない（真っ黒な）画面か。折りたためる端末で、使われていないほうの画面を見分ける。
    public var isBlank: Bool {
        guard let surface, IOSurfaceGetPixelFormat(surface) == 0x4247_5241 else { return false }
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let pixels = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        let (width, height, stride) = (IOSurfaceGetWidth(surface), IOSurfaceGetHeight(surface), IOSurfaceGetBytesPerRow(surface))
        for y in Swift.stride(from: 0, to: height, by: 6) {
            for x in Swift.stride(from: 0, to: width, by: 6) {
                let pixel = pixels + y * stride + x * 4
                if max(pixel[0], pixel[1], pixel[2]) > 16 { return false }
            }
        }
        return true
    }

    /// ツリーの画面と形が合っていないか。iPhone Duo を開閉すると、映す画面が変わる。
    public func needsReselect(for screenSize: CGSize) -> Bool {
        let pixels = pixelSize
        guard pixels.width > 0, pixels.height > 0, screenSize.width > 0, screenSize.height > 0 else { return false }
        return abs(pixels.width / pixels.height - screenSize.width / screenSize.height) > 0.005
    }

    /// 今の画面の IOSurface（端末の画素単位）。
    public var surface: IOSurfaceRef? {
        framebuffer.surface
    }

    /// 画素の大きさ。
    public var pixelSize: CGSize {
        guard let surface else { return .zero }
        return CGSize(width: IOSurfaceGetWidth(surface), height: IOSurfaceGetHeight(surface))
    }

    /// 画面が変わるたびに呼ばれる（呼ばれるキューは決まっていない）。
    public func start(onFrame: @escaping @Sendable () -> Void) {
        framebuffer.frameHandler = onFrame
        framebuffer.start()
    }

    public func stop() {
        framebuffer.stop()
        framebuffer.frameHandler = nil
    }

    /// 正しい向きの画像。
    public func copyImage() -> CGImage? {
        guard let image = framebuffer.copyImage(), isSideways else { return framebuffer.copyImage() }
        guard let context = CGContext(
            data: nil, width: image.height, height: image.width, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.translateBy(x: 0, y: CGFloat(image.width))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
