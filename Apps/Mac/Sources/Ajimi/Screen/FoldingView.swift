import AppKit
import AXSimCore
import SwiftUI

/// 開閉の途中の iPhone Duo。外側と内側の画面を映したまま、表紙を立体で回す。
struct FoldingView: NSViewRepresentable {
    let model: AppModel
    let outer: DeviceProfile.Display
    let inner: DeviceProfile.Display
    let scale: CGFloat
    let degrees: Double
    var onActivate: (() -> Void)?

    func makeNSView(context: Context) -> FoldingNSView {
        FoldingNSView(outer: outer, inner: inner)
    }

    func updateNSView(_ view: FoldingNSView, context: Context) {
        view.model = model
        view.onActivate = onActivate
        view.update(degrees: degrees, scale: scale)
        model.foldSignal.handler = { [weak view] in view?.refreshContents() }
        view.refreshContents()
    }
}

final class FoldingNSView: NSView {
    weak var model: AppModel?
    var onActivate: (() -> Void)?

    private let stage = CALayer()
    private let base = CALayer()
    private let front = CALayer()
    private let back = CALayer()
    private let frontShade = CALayer()
    private let backShade = CALayer()
    private let outerBody: BodyLayer
    private let innerLeft: BodyLayer
    private let innerRight: BodyLayer
    private let baseEdge: EdgeStack
    private let frontEdge: EdgeStack
    private let backEdge: EdgeStack
    private var degrees = 0.0
    private var scale: CGFloat = 1
    private var touching: FoldGeometry.Face?

    init(outer: DeviceProfile.Display, inner: DeviceProfile.Display) {
        outerBody = BodyLayer(display: outer)
        innerLeft = BodyLayer(display: inner)
        innerRight = BodyLayer(display: inner)
        frontEdge = EdgeStack(display: outer, part: CGRect(x: 0, y: 0, width: 1, height: 1))
        backEdge = EdgeStack(display: inner, part: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        baseEdge = EdgeStack(display: inner, part: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(stage)
        for edge in [baseEdge, backEdge, frontEdge] {
            edge.slices.forEach(stage.addSublayer)
        }
        for (panel, body) in [(base, innerRight), (back, innerLeft), (front, outerBody)] {
            panel.addSublayer(body)
            stage.addSublayer(panel)
        }
        base.masksToBounds = true
        back.masksToBounds = true
        for (shade, panel) in [(frontShade, front), (backShade, back)] {
            shade.backgroundColor = NSColor.black.cgColor
            panel.addSublayer(shade)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Simulator Screen"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 片側の厚み。Xcode が持つ iPhone Duo の立体モデル（V68.usdz）で、約 5.2 mm だった。
    private static let thicknessInInches: CGFloat = 5.2 / 25.4

    private var geometry: FoldGeometry {
        func scaled(_ size: CGSize) -> CGSize { CGSize(width: size.width * scale, height: size.height * scale) }
        return FoldGeometry(degrees: degrees, closedSize: scaled(outerBody.display.bodySize), openSize: scaled(innerRight.display.bodySize),
                            thickness: Self.thicknessInInches * innerRight.display.pointsPerInch * scale)
    }

    func update(degrees: Double, scale: CGFloat) {
        self.degrees = degrees
        self.scale = scale
        arrange()
    }

    override func layout() {
        super.layout()
        arrange()
    }

    private func arrange() {
        let fold = geometry
        let radians = fold.radians
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = bounds
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / fold.distance
        stage.sublayerTransform = CATransform3DConcat(CATransform3DMakeRotation(fold.tilt, 1, 0, 0), perspective)

        /// `depth` は、内側の画面の面から、外へ向かう距離。
        func place(_ panel: CALayer, face: FoldGeometry.Face, depth: CGFloat) {
            panel.anchorPoint = CGPoint(x: face == .coverBack ? 1 : 0, y: 0.5)
            panel.bounds = CGRect(origin: .zero, size: fold.size(of: face))
            panel.position = CGPoint(x: bounds.midX, y: bounds.midY)
            // 表紙の裏は、裏返して貼る
            var transform = face == .coverBack ? CATransform3DMakeRotation(.pi, 0, 1, 0) : CATransform3DIdentity
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, 0, face == .base ? -depth : depth))
            if face != .base {
                transform = CATransform3DConcat(transform, CATransform3DMakeRotation(-radians, 0, 1, 0))
            }
            panel.transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(fold.hingeX, 0, -fold.recess))
        }
        place(base, face: .base, depth: 0)
        place(front, face: .coverFront, depth: fold.thickness)
        place(back, face: .coverBack, depth: 0)
        for (edge, face) in [(baseEdge, FoldGeometry.Face.base), (frontEdge, .coverFront), (backEdge, .coverBack)] {
            for (index, slice) in edge.slices.enumerated() {
                // 画面のある面とは重ねない
                place(slice, face: face, depth: fold.thickness * (CGFloat(index) + 0.5) / CGFloat(edge.slices.count))
                slice.isHidden = face != .base && face != fold.coverFace
            }
        }
        front.isHidden = fold.coverFace != .coverFront
        back.isHidden = !front.isHidden

        outerBody.arrange(scale: scale, x: 0)
        innerLeft.arrange(scale: scale, x: 0)
        innerRight.arrange(scale: scale, x: -fold.openSize.width / 2)
        // 傾いた面は、光が当たりにくいぶん暗くする
        for (shade, body) in [(frontShade, outerBody), (backShade, innerLeft)] {
            shade.frame = body.frame
            shade.mask = body.silhouette()
            shade.opacity = Float(0.45 * sin(radians))
        }
        CATransaction.commit()
    }

    func refreshContents() {
        guard let model else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stream in [model.stream, model.standby].compactMap({ $0 }) {
            for body in stream.isSideways ? [innerLeft, innerRight] : [outerBody] {
                body.show(stream.surface)
            }
        }
        CATransaction.commit()
    }

    // MARK: - 指

    /// 途中まで開いたままでも触れるように、傾きを戻して、画面の上の位置に直す。
    private func devicePoint(_ event: NSEvent, on face: FoldGeometry.Face) -> CGPoint? {
        guard let display = model?.display, display.isSideways == (face != .coverFront) else { return nil }
        let fold = geometry
        let local = convert(event.locationInWindow, from: nil)
        guard let point = fold.unproject(CGPoint(x: local.x - bounds.midX, y: local.y - bounds.midY), on: face) else { return nil }
        let size = display.bodySize
        let x = switch face {
        case .coverFront: point.x / scale
        case .coverBack: size.width / 2 - point.x / scale
        case .base: size.width / 2 + point.x / scale
        }
        return CGPoint(x: x - display.insets.left, y: size.height / 2 - point.y / scale - display.insets.top)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let local = convert(event.locationInWindow, from: nil)
        guard let face = geometry.hit(CGPoint(x: local.x - bounds.midX, y: local.y - bounds.midY))?.face,
              let size = model?.display?.pointSize, let point = devicePoint(event, on: face),
              CGRect(origin: .zero, size: size).contains(point) else { return }
        touching = face
        model?.clearFocus()
        model?.touchDown(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let touching, let point = devicePoint(event, on: touching) else { return }
        model?.touchMove(to: point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let face = touching else { return }
        touching = nil
        model?.touchUp(at: devicePoint(event, on: face) ?? .zero)
    }
}

/// 端末の側面。輪郭を薄く切った板を重ねて、角の丸みまで厚みを付ける。
private struct EdgeStack {
    let slices: [CALayer]

    @MainActor
    init(display: DeviceProfile.Display, part: CGRect, count: Int = 24) {
        let image = DeviceFrame.image(for: display)
        slices = (0..<count).map { index in
            let slice = CALayer()
            // 真ん中がふくらんだ金属に見えるよう、両端を暗くする
            let height = CGFloat(index) / CGFloat(count - 1)
            slice.contents = image.map { Self.tinted($0, NSColor(white: 0.28 + 0.34 * sin(height * .pi), alpha: 1)) }
            slice.contentsRect = part
            slice.contentsGravity = .resize
            return slice
        }
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { bounds in
            image.draw(in: bounds)
            color.setFill()
            bounds.fill(using: .sourceAtop)
            return true
        }
    }
}

/// 端末の枠と画面を 1 枚にした層。
private final class BodyLayer: CALayer {
    let display: DeviceProfile.Display
    private let screen = CALayer()
    private let surface = CALayer()

    init(display: DeviceProfile.Display) {
        self.display = display
        super.init()
        contents = MainActor.assumeIsolated { DeviceFrame.image(for: display) }
        contentsGravity = .resize
        screen.backgroundColor = NSColor.black.cgColor
        surface.contentsGravity = .resize
        screen.addSublayer(surface)
        addSublayer(screen)
    }

    /// 動きの途中の写しを作るときに、Core Animation が呼ぶ。
    override init(layer: Any) {
        display = (layer as! BodyLayer).display
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func arrange(scale: CGFloat, x: CGFloat) {
        let (body, insets, size) = (display.bodySize, display.insets, display.pointSize)
        frame = CGRect(x: x, y: 0, width: body.width * scale, height: body.height * scale)
        screen.frame = CGRect(x: insets.left * scale, y: insets.bottom * scale, width: size.width * scale, height: size.height * scale)
        let mask = CAShapeLayer()
        mask.path = upright(display.corners.shape(scale: scale).path(in: screen.bounds), height: screen.bounds.height)
        screen.mask = mask
        surface.bounds = display.isSideways ? CGRect(x: 0, y: 0, width: screen.bounds.height, height: screen.bounds.width) : screen.bounds
        surface.position = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        surface.setAffineTransform(display.isSideways ? CGAffineTransform(rotationAngle: -.pi / 2) : .identity)
    }

    /// 枠の外（角の外側）に影を付けないための形。
    func silhouette() -> CALayer {
        let mask = CALayer()
        mask.frame = bounds
        mask.contents = contents
        mask.contentsGravity = .resize
        return mask
    }

    /// SwiftUI の図形は下向き、層は上向きが正。
    private func upright(_ path: Path, height: CGFloat) -> CGPath {
        path.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)).cgPath
    }

    func show(_ content: IOSurfaceRef?) {
        surface.contents = content
        // 同じ IOSurface を入れ直しても描き直されない（SurfaceNSView と同じ）
        let selector = NSSelectorFromString("setContentsChanged")
        if surface.responds(to: selector) {
            surface.perform(selector)
        }
    }
}
