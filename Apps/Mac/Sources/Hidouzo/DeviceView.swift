import AppKit
import AXSimCore
import HidouzoKit
import SwiftUI

/// PR のアプリが動いている端末の画面
struct DeviceView: View {
    let model: AppModel
    let screen: DeviceScreen
    let request: OpenRequest
    let device: Device

    var body: some View {
        GeometryReader { geometry in
            let size = ScreenGeometry.fit(screen.pixelSize, in: geometry.size)
            let radius = size.width * (device.name.hasPrefix("iPad") ? 0.03 : 0.13)
            ScreenSurface(screen: screen)
                .frame(width: size.width, height: size.height)
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.black, lineWidth: 5).allowsHitTesting(false) }
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .padding(16)
        .frame(minWidth: 380, idealWidth: 420, maxWidth: .infinity, minHeight: 520, idealHeight: 820, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = screen.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.bar)
            }
        }
        .navigationTitle(request.title.isEmpty ? "PR #\(String(request.pullRequest))" : request.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup {
                Button("ホーム", systemImage: "house") { screen.pressHome() }
                    .help("ホーム画面に戻る").disabled(screen.touch == .unavailable)
                Menu("その他", systemImage: "ellipsis.circle") {
                    Button("最新のビルドで開き直す") { model.openPage(request) }
                    Button("Xcode の画面で開く") { Task { await model.openInXcode(device) } }
                    Divider()
                    Button("画面を閉じる") { model.closeScreen() }
                }
            }
        }
    }

    private var subtitle: String {
        let name = "PR #\(request.pullRequest)・\(device.name)（iOS \(device.osVersion)）"
        return screen.touch == .preparing ? "\(name)・操作の準備中" : name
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
