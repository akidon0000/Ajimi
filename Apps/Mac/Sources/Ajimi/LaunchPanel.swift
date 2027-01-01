import AppKit
import SwiftUI

/// 開いている途中の小皿を、画面の上の中央に浮かべる。ブラウザからフォーカスを奪わない
@MainActor
final class LaunchPanel {
    private static let size = NSSize(width: 260, height: 250)
    private let model: PullRequestModel
    private let panel: NSPanel
    private var hiding: Task<Void, Never>?

    init(model: PullRequestModel, onClick: @escaping () -> Void) {
        self.model = model
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: FloatingDish(model: model, onClick: onClick))
    }

    /// 窓が見えているときは、窓の中に皿を出すので、こちらは引っ込める
    func update(isWindowVisible: Bool) {
        if model.launch != nil, !isWindowVisible {
            hiding?.cancel()
            hiding = nil
            if !panel.isVisible { show() }
        } else if panel.isVisible, hiding == nil {
            hiding = Task {
                // 消える動きが終わってから片付ける
                if model.launch == nil { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled else { return }
                panel.orderOut(nil)
                hiding = nil
            }
        }
    }

    private func show() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - Self.size.width / 2, y: screen.visibleFrame.maxY - Self.size.height))
        panel.orderFrontRegardless()
    }
}

private struct FloatingDish: View {
    let model: PullRequestModel
    let onClick: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 消える間も、最後の中身を見せる
    @State private var shown: Launch?
    @State private var isOut = false

    var body: some View {
        VStack {
            if let shown {
                Button(action: onClick) {
                    LaunchView(launch: shown, isFloating: true).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Ajimi の窓を出す")
                .scaleEffect(isOut || reduceMotion ? 1 : 0.7)
                .opacity(isOut ? 1 : 0)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
        .onChange(of: model.launch, initial: true) { _, launch in
            if let launch { shown = launch }
            withAnimation(.spring(duration: 0.3, bounce: 0.2)) { isOut = launch != nil }
        }
    }
}
