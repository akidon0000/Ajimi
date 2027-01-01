import AXSimCore
import SwiftUI

/// 並べた画面（グリッド）と、その上の同期の帯。
extension ContentView {
    /// 並べている画面。1 台のときは今までどおり、複数のときは横に並べ、触った画面を操作の相手にする。
    @ViewBuilder
    var screenArea: some View {
        // 1 台のときも同じ作りで描く（台数が変わっても画面のビューを作り直さず、枠と見出しだけが出入りする）。
        // 2 台は横に並べ、3 台からは 2 段にする。どの段も同じ幅で割る
        let isMultiple = group.isMultiple
        VStack(spacing: 0) {
            if isMultiple {
                syncBar
            }
            paneGrid
        }
    }

    /// 並べた画面の上の細い帯。操作の同期のスイッチ。
    var syncBar: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { group.syncsInput }, set: { group.syncsInput = $0 })) {
                Label("Sync Input", systemImage: "link")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Send taps, swipes, buttons, keys and volume to every simulator in the view at once")
            Toggle(isOn: Binding(get: { group.syncsSettings }, set: { group.syncsSettings = $0 })) {
                Label("Sync Settings", systemImage: "slider.horizontal.3")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Apply setting changes (dark mode, text size, accessibility, location, camera, volume) to every simulator in the view")
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    var paneGrid: some View {
        let isMultiple = group.isMultiple
        return VStack(spacing: isMultiple ? 10 : 0) {
            ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: isMultiple ? 10 : 0) {
                    ForEach(row) { pane in
                        paneColumn(pane)
                    }
                    // 最後の段が短いときは、空きを同じ幅で埋めて、上の段と列をそろえる
                    ForEach(0..<(group.columns - row.count), id: \.self) { _ in
                        Color.clear
                    }
                }
            }
        }
        .padding(isMultiple ? 10 : 0)
    }

    func paneColumn(_ pane: AppModel) -> some View {
        let isMultiple = group.isMultiple
        let isActive = isMultiple && pane === group.active
        return VStack(spacing: 0) {
            if isMultiple {
                paneHeader(pane, isActive: isActive)
            }
            // 見出しは上に付け、画面は残りの高さいっぱいに広げる
            screenArea(for: pane, showsHeader: isMultiple)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { if let udid = pane.selectedDevice?.udid { PullRequestPaneOverlay(model: pullRequests, udid: udid) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(isActive ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 12))
        // 画面の外の余白や下のボタンを押しても、この画面を操作の相手にする
        .contentShape(.rect)
        .simultaneousGesture(TapGesture().onEnded { group.activate(pane) })
        .dropDestination(for: String.self) { items, _ in
            guard isMultiple, let udid = items.first else { return false }
            withAnimation(.snappy) { group.move(udid: udid, before: pane) }
            return true
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isActive ? Color.accentColor : Color.primary.opacity(isMultiple ? 0.1 : 0), lineWidth: isActive ? 2 : 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pane.selectedDevice?.name ?? String(localized: "Simulator"))
    }

    /// 画面の見出し。つかんでドラッグすると、ほかの画面の位置へ並べ替えられる。
    func paneHeader(_ pane: AppModel, isActive: Bool) -> some View {
        paneHeaderRow(pane, isActive: isActive)
            .padding(.horizontal, 10)
            .padding(.top, 8)
    }

    func paneHeaderRow(_ pane: AppModel, isActive: Bool) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(pane.selectedDevice?.name ?? String(localized: "Simulator"))
                    .font(.callout)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if let device = pane.selectedDevice {
                    Text("\(device.deviceTypeName) · \(device.runtimeName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { group.activate(pane) }
            .draggable(pane.selectedDevice?.udid ?? "") {
                Text(pane.selectedDevice?.name ?? "")
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            .help("Drag to rearrange")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            Button {
                group.remove(pane)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove this simulator from the view")
            .accessibilityLabel("Remove from View")
        }
    }

    @ViewBuilder
    func screenArea(for pane: AppModel, showsHeader: Bool) -> some View {
        if let device = pane.selectedDevice {
            if device.isBooted, pane.stream != nil {
                VStack(spacing: 0) {
                    ScreenView(model: pane, onActivate: showsHeader ? { group.activate(pane) } : nil, isCompact: showsHeader)
                    DeviceButtonBar(model: pane)
                        .padding(.bottom, showsHeader ? 6 : 14)
                }
            } else {
                ContentUnavailableView {
                    Label("\(device.name) is not running", systemImage: "iphone.slash")
                } description: {
                    Text("Boot the simulator to inspect its accessibility.")
                } actions: {
                    Button(pane.isBooting ? "Booting…" : "Boot") {
                        Task { await pane.bootSelected() }
                    }
                    .disabled(pane.isBooting)
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            ContentUnavailableView(
                "No Simulator",
                systemImage: "iphone",
                description: Text("Install an iOS simulator runtime in Xcode, then choose a device from the toolbar.")
            )
        }
    }
}
