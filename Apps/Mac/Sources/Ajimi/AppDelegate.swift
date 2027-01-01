import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = AppModel()
    private var window: NSWindow?
    private lazy var panel = LaunchPanel(model: model) { [weak self] in self?.showWindow() }
    private var openedByLink = false

    func applicationWillFinishLaunching(_: Notification) {
        model.onPresent = { [weak self] in self?.showWindow() }
        model.onLaunchChange = { [weak self] in self?.updatePanel() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        Task {
            await model.loadDevices()
            // リンクで起動したときは、小皿だけを出す。窓は、アプリが動いてから出す
            if !openedByLink { showWindow() }
        }
    }

    func application(_: NSApplication, open urls: [URL]) {
        openedByLink = true
        if window?.isVisible == true { showWindow() }
        urls.forEach(model.receive)
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows || window?.isVisible != true { showWindow() }
        return false
    }

    func applicationWillTerminate(_: Notification) { model.closeScreen() }
    func windowWillClose(_: Notification) {
        model.closeScreen()
        // 開いている途中なら、続きは小皿で見せる
        panel.update(isWindowVisible: false)
    }

    private func showWindow() {
        let window = window ?? makeWindow()
        self.window = window
        // 前面に出る許しが macOS から出ないこともある。そのときも、ほかのアプリの窓の後ろには回さない
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKey()
        updatePanel()
    }

    private func updatePanel() { panel.update(isWindowVisible: window?.isVisible == true) }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: ContentView(model: model))
        content.sceneBridgingOptions = [.title, .toolbars]
        content.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "Ajimi"
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 640, height: 880))
        window.center()
        // 前の版の小さい窓の大きさ（"main"）は引き継がない。上のボタンが隠れる
        window.setFrameAutosaveName("device")
        return window
    }
}
