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
            .help("Copy the selected simulator’s settings (dark mode, text size, accessibility, location, camera, volume) to every simulator in the view, and keep later changes in sync")
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    var paneGrid: some View {
        let isMultiple = group.isMultiple
        let lifted = paneDrag.flatMap { drag in group.panes.firstIndex { $0 === drag.pane }.map { (index: $0, origin: drag.origin) } }
        return PaneGridLayout(spacing: Self.paneSpacing, lifted: lifted) {
            ForEach(group.panes) { pane in
                let isLifted = paneDrag?.pane === pane
                paneColumn(pane)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(isLifted ? 1 : 0), in: RoundedRectangle(cornerRadius: 12))
                    .scaleEffect(isLifted ? 1.03 : 1)
                    .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: 18, y: 8)
                    .zIndex(isLifted ? 1 : 0)
            }
        }
        .coordinateSpace(.named(Self.paneSpace))
        .onGeometryChange(for: CGSize.self, of: \.size) { paneAreaSize = $0 }
        .padding(isMultiple ? 10 : 0)
    }

    static let paneSpacing: CGFloat = 10
    static let paneSpace = "panes"

    /// 見出しをつかんで動かす。カーソルが入ったマスの画面と入れ替わる。
    func rearrange(_ pane: AppModel) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.paneSpace))
            .onChanged { value in
                let grid = PaneGrid(count: group.panes.count, size: paneAreaSize, spacing: Self.paneSpacing)
                if paneDrag?.pane !== pane {
                    guard let index = group.panes.firstIndex(where: { $0 === pane }) else { return }
                    group.activate(pane)
                    withAnimation(.snappy(duration: 0.2)) {
                        paneDrag = PaneDrag(pane: pane, order: group.panes, startOrigin: grid.frame(at: index).origin)
                    }
                }
                paneDrag?.translation = value.translation
                guard let drag = paneDrag, let target = grid.index(at: value.location), group.panes[target] !== pane else { return }
                withAnimation(.snappy) { group.arrange(drag.order, moving: pane, to: target) }
            }
            .onEnded { _ in
                withAnimation(.snappy) { paneDrag = nil }
            }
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
            .gesture(rearrange(pane))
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
                    AppInfoBar(model: pane, builds: pullRequests.builds)
                    ScreenView(
                        model: pane, onActivate: showsHeader ? { group.activate(pane) } : nil, isCompact: showsHeader,
                        neighbors: group.panes.compactMap(\.profile?.scaleItem)
                    )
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
