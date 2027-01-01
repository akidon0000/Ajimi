import AXSimCore
import SwiftUI

/// 左のサイドバー。Device Hub と同じく、検索の欄と「Available」の一覧に、端末を 1 行ずつ並べる。
/// 行は、アイコン・名前・「Simulator」・OS のバージョン。選ぶとその端末に切り替わる。
struct DeviceSidebar: View {
    let group: PaneGroup
    private var model: AppModel {
        group.active
    }

    /// 「シミュレーターを管理」を選んだとき。一覧（アプリと名前）を開く。
    let onManage: () -> Void
    @Environment(\.openSimulatorWindow) private var openWindow
    @Environment(PullRequestModel.self) private var pullRequests
    @State private var query = ""
    @State private var hoveredUDID: String?
    @State private var renaming: SimulatorDevice?
    @State private var newName = ""
    @State private var deleting: SimulatorDevice?

    static let width: CGFloat = 244

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 10)
                .padding(.top, 10)
            Text("Available")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredDevices) { device in
                        row(for: device)
                    }
                }
                .padding(.horizontal, 8)
            }
            if !pullRequests.recents.isEmpty {
                Divider()
                RecentPullRequests(model: pullRequests)
            }
            Divider()
            HStack {
                Button {
                    onManage()
                } label: {
                    Label("Manage Simulators…", systemImage: "list.bullet")
                        .labelStyle(.iconOnly)
                }
                .help("Manage Simulators…")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: Self.width)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Simulators")
        .alert("Rename Simulator", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { device in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { Task { await model.renameDevice(udid: device.udid, to: newName) } }
        }
        .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { device in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(device) }
        } message: { _ in
            Text("The apps and data in this simulator will be deleted too. This can’t be undone.")
        }
        #if DEBUG
        .onAppear {
            DebugRemote.openWindow = { udid in openWindow(udid) }
        }
        #endif
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: Capsule())
    }

    private var filteredDevices: [SimulatorDevice] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return model.devices }
        return model.devices.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.runtimeName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private func row(for device: SimulatorDevice) -> some View {
        let isSelected = group.isShowing(device.udid)
        let isHovered = hoveredUDID == device.udid
        return HStack(spacing: 6) {
            sideBySideCheckbox(for: device, isShowing: isSelected)
            deviceButton(for: device, isSelected: isSelected)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.primary.opacity(0.12) : (isHovered ? Color.primary.opacity(0.05) : .clear), in: RoundedRectangle(cornerRadius: 8))
        .onHover { hovering in
            if hovering {
                hoveredUDID = device.udid
            } else if hoveredUDID == device.udid {
                hoveredUDID = nil
            }
        }
        .contextMenu { contextMenu(for: device) }
    }

    /// 端末の名前と OS のバージョンの行。押すと、その端末に切り替える。
    private func deviceButton(for device: SimulatorDevice, isSelected: Bool) -> some View {
        Button {
            // ⌘ を押して選んでも、並べる・外すを切り替えられる（最大 8 台）
            if NSEvent.modifierFlags.contains(.command) {
                group.toggle(udid: device.udid)
            } else {
                group.show(udid: device.udid)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                        .font(.callout)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("\(device.deviceTypeName) · \(Text("Simulator"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Text(Self.version(of: device.runtimeName))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(device.name) · \(device.deviceTypeName) · \(device.runtimeName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name), \(device.deviceTypeName), \(device.runtimeName)")
        .accessibilityValue(device.isBooted ? Text("Running") : Text("Not Running"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// 並べて表示するかのチェックボックス（いつも出す）。最後の 1 台は外せない。上限（8 台）のときは、増やせない。
    private func sideBySideCheckbox(for device: SimulatorDevice, isShowing: Bool) -> some View {
        let isLast = isShowing && !group.isMultiple
        let isFull = !isShowing && group.panes.count >= PaneGroup.maxPanes
        return Button {
            group.toggle(udid: device.udid)
        } label: {
            Image(systemName: isShowing ? "checkmark.square.fill" : "square")
                .font(.system(size: 16))
                .foregroundStyle(isShowing ? Color.accentColor : Color.secondary)
                .frame(width: 22, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLast || isFull)
        .help(isShowing ? (isLast ? "At least one simulator stays in the view" : "Remove from the side-by-side view") : (isFull ? "Up to 8 simulators can be shown at once" : "Show side by side with the others (up to 8)"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Show \(device.name) Side by Side")
        .accessibilityValue(isShowing ? Text("On") : Text("Off"))
        .accessibilityAddTraits(.isToggle)
    }

    @ViewBuilder
    private func contextMenu(for device: SimulatorDevice) -> some View {
        if group.isShowing(device.udid) {
            if group.isMultiple {
                Button("Remove from View") { group.toggle(udid: device.udid) }
            }
        } else {
            Button("Show Side by Side") { group.toggle(udid: device.udid) }
        }
        Button("Open in New Window") { openWindow(device.udid) }
        if device.isBooted {
            if let pane = group.panes.first(where: { $0.selectedDevice?.udid == device.udid }) {
                Button("Reconnect Accessibility") { Task { await pane.reconnectAccessibility() } }
            }
            Button("Shut Down \(device.name)") {
                group.show(udid: device.udid)
                Task { await group.active.shutdownSelected() }
            }
        }
        Divider()
        Button("Rename…") {
            newName = device.name
            renaming = device
        }
        // 起動中の端末は、simctl が複製できない
        Button("Duplicate") { Task { await model.duplicate(device) } }
            .disabled(device.isBooted)
        Divider()
        Button("Delete…", role: .destructive) { deleting = device }
    }

    private func delete(_ device: SimulatorDevice) {
        if group.isMultiple, let pane = group.panes.first(where: { $0.selectedDevice?.udid == device.udid }) {
            group.remove(pane)
        }
        let model = model
        Task { await model.delete(device) }
    }

    /// 「iOS 27.0」から「27.0」を取り出す。
    static func version(of runtimeName: String) -> String {
        runtimeName.split(separator: " ").last.map(String.init) ?? runtimeName
    }
}
