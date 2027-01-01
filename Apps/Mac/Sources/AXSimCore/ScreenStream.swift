import AXSimBridge
import CoreGraphics
import Foundation
import IOSurface

/// シミュレーターの画面の更新を追う。アプリの表示に使う。
public final class ScreenStream: @unchecked Sendable {
    private let framebuffer: AXSBFramebuffer

    /// 表示している画面の形（ポイント）。画面が複数ある端末で、どの画面を映すかを決めるのに使う。
    public let pointSize: CGSize

    public init(session: SimulatorSession, pointSize: CGSize = .zero) throws {
        framebuffer = try session.makeFramebuffer(pointSize: pointSize)
        self.pointSize = pointSize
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

    public func copyImage() -> CGImage? {
        framebuffer.copyImage()
    }
}
