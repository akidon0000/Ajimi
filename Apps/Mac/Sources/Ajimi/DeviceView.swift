import AppKit
import AXSimCore
import AjimiKit
import SwiftUI

/// PR のアプリが動いている端末
struct DeviceView: View {
    let screen: DeviceScreen
    let device: Device
    private static let bezel: CGFloat = 7

    var body: some View {
        GeometryReader { geometry in
            let pixels = screen.pixelSize
            let size = ScreenGeometry.fit(pixels, in: CGSize(width: max(0, geometry.size.width - 40), height: max(0, geometry.size.height - 32)))
            let radius = size.width * (device.name.hasPrefix("iPad") ? 0.03 : 0.13)
            ScreenSurface(screen: screen)
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .padding(Self.bezel)
            .background {
                // 枠は画面の外に付け、アプリの端を隠さない
                RoundedRectangle(cornerRadius: radius + Self.bezel, style: .continuous).fill(.black)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
            }
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .overlay(alignment: .top) {
            if let message = screen.message {
                HStack(spacing: 10) {
                    Text(message).font(.callout)
                    Button("閉じる", systemImage: "xmark") { screen.message = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .padding(10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: screen.message)
    }
}

/// 端末の画面をそのまま映し、マウス、トラックパッド、キーボードを受ける
private struct ScreenSurface: NSViewRepresentable {
    let screen: DeviceScreen

    func makeNSView(context _: Context) -> SurfaceView { SurfaceView() }
    func updateNSView(_ view: SurfaceView, context _: Context) { view.show(screen) }
}

private final class SurfaceView: NSView {
    private var screen: DeviceScreen?
    private var scroll = ScrollFinger()
    private var isTouching = false
    private var resignObserver: (any NSObjectProtocol)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.backgroundColor = .black
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Simulator の画面")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("使わない") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    func show(_ screen: DeviceScreen) {
        if self.screen !== screen {
            self.screen = screen
            screen.onFrame = { [weak self] in self?.redraw() }
        }
        redraw()
    }

    private func redraw() {
        guard let layer, let surface = screen?.stream.surface else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        // 同じ IOSurface を入れ直しても描き直されないので、中身が変わったことを伝える（QuartzCore の非公開メソッド）
        let changed = NSSelectorFromString("setContentsChanged")
        if layer.responds(to: changed) { layer.perform(changed) }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        guard let window else { return }
        // 別の窓に移ると、押していたキーを離した知らせが来ない
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screen?.releaseKeys() }
        }
        DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
    }

    private func position(_ event: NSEvent) -> CGPoint? { ScreenGeometry.ratio(of: convert(event.locationInWindow, from: nil), in: bounds.size) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let point = position(event) else { return }
        isTouching = true
        screen?.send(scroll.ended() + [.down(point)])
    }

    override func mouseDragged(with event: NSEvent) {
        if isTouching, let point = position(event) { screen?.send([.move(point)]) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isTouching, let point = position(event) else { return }
        isTouching = false
        screen?.send([.up(point)])
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isTouching, let point = position(event) else { return }
        let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
        if event.phase.contains(.began) {
            screen?.send(scroll.began(at: point))
        } else if event.phase.contains(.changed) {
            screen?.send(scroll.moved(by: delta, in: bounds.size, at: point))
        } else if !event.phase.isDisjoint(with: [.ended, .cancelled]) {
            screen?.send(scroll.ended())
        } else if !event.hasPreciseScrollingDeltas {
            // 段ごとに回るホイールには始まりと終わりが無いので、1 段を短いなぞりにする
            let step = CGSize(width: delta.width * 12, height: delta.height * 12)
            screen?.send(scroll.began(at: point) + scroll.moved(by: step, in: bounds.size, at: point) + scroll.ended())
        }
        // 指を離したあとの慣性は送らない。iOS が自分で付ける
    }

    override func keyDown(with event: NSEvent) { screen?.keyDown(event.keyCode, withCommand: event.modifierFlags.contains(.command)) }
    override func keyUp(with event: NSEvent) { screen?.keyUp(event.keyCode) }
    override func flagsChanged(with event: NSEvent) { screen?.modifierChanged(event.keyCode) }
    override func resignFirstResponder() -> Bool {
        screen?.releaseKeys()
        return super.resignFirstResponder()
    }
}
