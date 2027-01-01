import AppKit
import AXSimCore
import SwiftUI

/// シミュレーターの画面と、その上に重ねる枠線。
struct ScreenView: View {
    let model: AppModel
    /// この画面を触ったとき（複数並べているとき、触った画面を操作の相手にする）。
    var onActivate: (() -> Void)?
    /// 複数並べているとき。枠の中で、余白を減らして縦いっぱいに広げる。
    var isCompact = false
    /// 並べている端末の大きさ。実物と同じ大きさの比で描く。
    var neighbors: [DeviceScale.Item] = []
    @State private var sideButtons = SideButtonState()

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.size.inset(by: isCompact ? 6 : (geometry.size.width < 500 ? 10 : 24))
            Group {
                if let display = model.display, let item = model.profile?.scaleItem {
                    let scale = DeviceScale.factor(for: item, among: neighbors, in: bounds)
                    if model.showsFold, let displays = model.profile?.displays {
                        FoldingView(model: model, outer: displays[0], inner: displays[1], scale: scale, degrees: model.hingeAngle, onActivate: onActivate)
                            .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
                    } else {
                        framed(display, scale: scale)
                    }
                } else {
                    plain(in: bounds)
                }
            }
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Simulator Screen")
    }

    /// 端末の枠の絵に、画面をはめて描く。
    private func framed(_ display: DeviceProfile.Display, scale: CGFloat) -> some View {
        let size = CGSize(width: display.pointSize.width * scale, height: display.pointSize.height * scale)
        let insets = display.insets
        return screen(size: size)
            .clipShape(display.corners.shape(scale: scale))
            .padding(EdgeInsets(top: insets.top * scale, leading: insets.left * scale, bottom: insets.bottom * scale, trailing: insets.right * scale))
            .background {
                if let image = DeviceFrame.image(for: display) {
                    DeviceSideButtons(display: display, scale: scale, state: sideButtons)
                    Image(nsImage: image).resizable().interpolation(.high).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay { DeviceSideButtonAreas(model: model, display: display, scale: scale, state: $sideButtons) }
            .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }

    /// 機種の形が分からないとき。
    private func plain(in bounds: CGSize) -> some View {
        let fitted = Self.aspectFit(model.screenSizePoints, in: bounds)
        let shape = RoundedRectangle(cornerRadius: fitted.width * 0.1, style: .continuous)
        return screen(size: fitted)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.85), lineWidth: 6).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }

    private func screen(size: CGSize) -> some View {
        let points = model.screenSizePoints
        return ZStack {
            SurfaceView(model: model, screenSize: points, onActivate: onActivate)
            OverlayView(model: model, scale: points.width > 0 ? size.width / points.width : 1)
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
    }

    static func aspectFit(_ size: CGSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let ratio = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * ratio, height: size.height * ratio)
    }
}

private extension CGSize {
    func inset(by value: CGFloat) -> CGSize {
        CGSize(width: max(0, width - value * 2), height: max(0, height - value * 2))
    }
}

/// IOSurface を CALayer にそのまま載せて表示する。マウスとキーボードもここで受ける。
struct SurfaceView: NSViewRepresentable {
    let model: AppModel
    let screenSize: CGSize
    var onActivate: (() -> Void)?

    func makeNSView(context: Context) -> SurfaceNSView {
        let view = SurfaceNSView()
        view.model = model
        return view
    }

    func updateNSView(_ view: SurfaceNSView, context: Context) {
        view.model = model
        view.onActivate = onActivate
        view.screenSize = screenSize
        view.stream = model.stream
        model.frameSignal.handler = { [weak view] in view?.refreshContents() }
        view.refreshContents()
    }
}

final class SurfaceNSView: NSView {
    weak var model: AppModel?
    var onActivate: (() -> Void)?
    var stream: ScreenStream?
    var screenSize = CGSize.zero
    private var scrollAccumulator: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.backgroundColor = NSColor.black.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Simulator Screen"))
        setAccessibilityHelp(String(localized: "Clicks and drags are sent to the simulator as taps and swipes, and two-finger trackpad scrolling drags the screen like a finger. Option-click or right-click moves the VoiceOver cursor to an element without touching it."))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    /// 画面が出たらすぐ矢印キーで動かせるよう、キーボードの受け手になる。
    private var resignKeyObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
        resignKeyObserver = nil
        guard let window else { return }
        // 別のアプリへ切り替えると、押していたキーの離す知らせが来ない。修飾キーが押されたままにならないよう、まとめて離す
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model?.releaseAllKeys() }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, window.firstResponder == nil || window.firstResponder === window else { return }
            window.makeFirstResponder(self)
        }
    }

    #if DEBUG
    /// ウィンドウの画像を書き出す間だけ、IOSurface の代わりに画像を描く（cacheDisplay は layer.contents を写さない）。
    nonisolated(unsafe) static var isSnapshotting = false

    override func draw(_ dirtyRect: NSRect) {
        guard Self.isSnapshotting, let image = stream?.copyImage(), let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: bounds)
        context.restoreGState()
    }
    #endif

    func refreshContents() {
        guard let root = self.layer, let stream, let surface = stream.surface else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layer = stream.isSideways ? turnedLayer(in: root) : root
        if !stream.isSideways {
            turned?.removeFromSuperlayer()
            turned = nil
        }
        layer.contents = surface
        // 同じ IOSurface を入れ直しても描き直されないので、中身が変わったことを伝える（QuartzCore の非公開メソッド）
        let selector = NSSelectorFromString("setContentsChanged")
        if layer.responds(to: selector) {
            layer.perform(selector)
        }
        CATransaction.commit()
    }

    /// 横倒しの画面を、時計回りに 90 度回して載せる層。
    private var turned: CALayer?

    private func turnedLayer(in root: CALayer) -> CALayer {
        let layer = turned ?? CALayer()
        if turned == nil {
            root.contents = nil
            layer.contentsGravity = .resize
            root.addSublayer(layer)
            turned = layer
        }
        layer.bounds = CGRect(x: 0, y: 0, width: bounds.height, height: bounds.width)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: root.contentsAreFlipped() ? .pi / 2 : -.pi / 2))
        return layer
    }

    override func layout() {
        super.layout()
        refreshContents()
    }

    /// ビューの座標を端末のポイントに直す。
    private func devicePoint(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(x: local.x / bounds.width * screenSize.width, y: local.y / bounds.height * screenSize.height)
    }

    private var isTouching = false

    /// クリックは、押す・動かす・離すを、そのまま指としてシミュレーターに送る。
    /// Option を押したクリックと右クリックは、触らずにカーソルだけを移す（ax-simulator の ADR 0023）。
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivate?()
        let point = devicePoint(event)
        // トラックパッドでなぞっている途中なら、その指を先に離す
        dragScroll(.ended, at: point, delta: .zero)
        if event.modifierFlags.contains(.option) {
            MainActor.assumeIsolated { model?.focus(at: point) }
            return
        }
        // 画面を触ったら、選んでいた要素のフォーカスは外す（ax-simulator の ADR 0025）
        MainActor.assumeIsolated { model?.clearFocus() }
        isTouching = true
        MainActor.assumeIsolated { model?.touchDown(at: point) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTouching else { return }
        let point = devicePoint(event)
        MainActor.assumeIsolated { model?.touchMove(to: point) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isTouching else { return }
        isTouching = false
        let point = devicePoint(event)
        MainActor.assumeIsolated { model?.touchUp(at: point) }
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        let point = devicePoint(event)
        MainActor.assumeIsolated { model?.focus(at: point) }
    }

    /// トラックパッドのスクロールで、いま指を置いている位置（端末のポイント）。
    private var scrollFinger: CGPoint?

    /// トラックパッドを 2 本指で動かすと、iOS の画面を 1 本の指でなぞるのと同じにする（中身が指についてくる）。
    /// 段ごとに回るマウスのホイールでは、VoiceOver の 3 本指スワイプと同じく 1 ページずつ送る。
    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !isTouching {
            // 指を離したあとの慣性（momentumPhase だけが付く段）は送らない。iOS が自分で慣性をつける
            if let phase = ScrollPhase(event.phase) {
                dragScroll(phase, at: devicePoint(event), delta: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
            }
            return
        }
        scrollAccumulator += event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 120 : 6
        guard abs(scrollAccumulator) >= threshold else { return }
        // ホイールを下に回す（中身を上へ送る）と、iOS の 3 本指の上スワイプと同じく次のページへ
        let action: ElementAction = scrollAccumulator < 0 ? .scrollDown : .scrollUp
        scrollAccumulator = 0
        let point = devicePoint(event)
        MainActor.assumeIsolated { model?.scroll(action, at: point) }
    }

    enum ScrollPhase {
        case began
        case changed
        case ended

        init?(_ phase: NSEvent.Phase) {
            if phase.contains(.began) {
                self = .began
            } else if phase.contains(.changed) {
                self = .changed
            } else if phase.contains(.ended) || phase.contains(.cancelled) {
                self = .ended
            } else {
                return nil
            }
        }
    }

    // キーボードの扱いは SurfaceNSView+Keyboard.swift

    override func keyDown(with event: NSEvent) {
        if !handleKeyDown(event) {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if !handleKeyUp(event) {
            super.keyUp(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if !handleFlagsChanged(event) {
            super.flagsChanged(with: event)
        }
    }

    override func resignFirstResponder() -> Bool {
        releaseKeys()
        return super.resignFirstResponder()
    }

    /// スクロールの 1 段を、指の押す・動かす・離すに直して送る。
    /// `delta` はビューのポイントで、Mac の向きの設定（ナチュラルかどうか）を反映済みの値。
    /// 中身が動く向きに指を動かせばよいので、そのまま足す。
    func dragScroll(_ phase: ScrollPhase, at point: CGPoint, delta: CGSize) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        switch phase {
        case .began:
            scrollFinger = point
            MainActor.assumeIsolated { model?.touchDown(at: point) }
        case .changed:
            guard let finger = scrollFinger else {
                // 始まりを取りこぼしたときは、今の位置から始める
                dragScroll(.began, at: point, delta: .zero)
                return
            }
            let moved = CGPoint(
                x: min(max(finger.x + delta.width / bounds.width * screenSize.width, 0), screenSize.width),
                y: min(max(finger.y + delta.height / bounds.height * screenSize.height, 0), screenSize.height)
            )
            scrollFinger = moved
            MainActor.assumeIsolated { model?.touchMove(to: moved) }
        case .ended:
            guard let finger = scrollFinger else { return }
            scrollFinger = nil
            MainActor.assumeIsolated { model?.touchUp(at: finger) }
        }
    }
}
