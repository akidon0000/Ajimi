import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = PullRequestModel()
    let windows = WindowStore()
    private var groups: [NSWindow: PaneGroup] = [:]
    private lazy var panel = LaunchPanel(model: model) { [weak self] in self?.showWindow() }
    private var openedByLink = false

    private var window: NSWindow? {
        groups.keys.first { $0.isMainWindow } ?? groups.keys.first
    }

    func applicationWillFinishLaunching(_: Notification) {
        model.openDevices = { [weak self] in self?.openDevices() ?? [] }
        model.onPresent = { [weak self] in self?.showWindow() }
        model.onShowDevice = { [weak self] in self?.show(device: $0) }
        model.onLaunchChange = { [weak self] in self?.updatePanel() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        Task {
            // リンクで起動したときは、小皿だけを出す。窓は、アプリが動いてから出す
            if !openedByLink { showWindow() }
        }
    }

    func application(_: NSApplication, open urls: [URL]) {
        openedByLink = true
        if window?.isVisible == true { showWindow() }
        urls.forEach(model.receive)
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if window?.isVisible != true { showWindow() }
        return false
    }

    func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.front = groups[window]
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        groups.removeValue(forKey: closed)?.stopAll()
        closed.contentViewController = nil
        windows.front = window.flatMap { groups[$0] }
        guard groups.isEmpty else { return }
        model.close()
        // 開いている途中なら、続きは小皿で見せる
        panel.update(isWindowVisible: false)
    }

    private func showWindow() {
        let window = window ?? makeWindow()
        // 前面に出る許しが macOS から出ないこともある。そのときも、ほかのアプリの窓の後ろには回さない
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKey()
        updatePanel()
    }

    private func show(device udid: String) {
        showWindow()
        guard let group = windows.front else { return }
        group.lead.preferredUDID = udid
        if !group.lead.devices.isEmpty { group.show(udid: udid) }
    }

    /// 全部の窓で、チェックを入れて開いている端末。前面の窓のものから
    private func openDevices() -> [String] {
        let front = windows.front
        let all = (front.map { [$0] } ?? []) + groups.values.filter { $0 !== front }
        var seen = Set<String>()
        return all.flatMap(\.panes).compactMap { $0.selectedDevice?.udid ?? $0.preferredUDID }.filter { seen.insert($0).inserted }
    }

    private func updatePanel() { panel.update(isWindowVisible: window?.isVisible == true) }

    @discardableResult
    private func makeWindow(udid: String? = nil) -> NSWindow {
        let group = PaneGroup()
        group.lead.preferredUDID = udid
        let root = SimulatorWindow(group: group)
            .environment(model)
            .environment(\.openSimulatorWindow) { [weak self] udid in
                self?.makeWindow(udid: udid).makeKeyAndOrderFront(nil)
            }
        let content = NSHostingController(rootView: root)
        content.sceneBridgingOptions = [.title, .toolbars]
        content.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "Ajimi"
        // 端末の名前は一覧と画面の見出しにあるので、上には出さない。名前そのものは「ウインドウ」メニューで使う
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 1320, height: 920))
        window.center()
        if groups.isEmpty { window.setFrameAutosaveName("simulator") }
        groups[window] = group
        windows.front = group
        return window
    }
}
