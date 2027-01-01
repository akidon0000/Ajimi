import AXSimCore
import SwiftUI
import UniformTypeIdentifiers

/// Device Hub と同じ、設定の一覧。名前を左に、値（トグル・スライダー・選択）を右に置いた行を、枠でまとめて並べる。
/// コントロールセンター（マス）と同じ操作を、別の見せ方で出す。
struct SettingsListView: View {
    let model: AppModel
    @State private var showsLocationEditor = false
    private let library = LocationLibrary.shared

    static let width: CGFloat = 340

    /// 一覧の上のグループ。残りの設定は次のグループにまとめる。
    private let display: [AccessibilitySetting] = [.reduceMotion, .increaseContrast, .buttonShapes, .reduceTransparency, .voiceOver]
    private var others: [AccessibilitySetting] {
        AccessibilitySetting.allCases.filter { !display.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                cameraGroup
                group {
                    row(symbol: "location", title: "Location") { locationMenu }
                    if let route = model.playingRoute {
                        row(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Playing") {
                            HStack {
                                Text(route.name)
                                    .lineLimit(1)
                                Button("Stop") { Task { await model.syncSettings { $0.stopRoute() } } }
                            }
                        }
                    }
                }
                group {
                    row(symbol: "speaker.wave.2", title: "Volume") { volumeSlider }
                    row(symbol: model.settings.speakAloud ? "speaker.wave.2.fill" : "speaker.slash", title: "Mute") {
                        // ミュート: Mac の声での読み上げを止める（入れている間は、読み上げない）
                        Toggle("Mute", isOn: Binding(get: { !model.settings.speakAloud }, set: { model.settings.speakAloud = !$0; model.syncOverlay(\.speakAloud) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .help("Mute the Mac’s voice that reads the focused element aloud")
                    }
                }
                group {
                    row(symbol: "circle.lefthalf.filled", title: "Dark Mode") { appearanceSwitch }
                    row(symbol: "textformat.size", title: "Text Size") { textSizeSlider }
                    ForEach(display, id: \.self) { setting in
                        row(symbol: setting.symbol, title: setting.title) { toggle(setting) }
                    }
                }
                group {
                    ForEach(others, id: \.self) { setting in
                        row(symbol: setting.symbol, title: setting.title) { toggle(setting) }
                    }
                }
                group {
                    overlayRow(symbol: "square.dashed", title: "Element Frames", \.showFrames)
                    overlayRow(symbol: "list.number", title: "Order Numbers", \.showNumbers)
                    overlayRow(symbol: "arrow.right.circle", title: "Next Element", \.showNext)
                    overlayRow(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Navigation Path", \.showPath)
                    overlayRow(symbol: "exclamationmark.triangle", title: "Issue Markers", \.showIssues)
                    overlayRow(symbol: "arrow.clockwise", title: "Refresh Automatically", \.autoRefresh)
                    overlayRow(symbol: "checkmark.seal", title: "Audit Automatically", \.autoAudit)
                }
            }
            .padding(14)
        }
        .frame(minWidth: 280, maxWidth: .infinity)
        .task(id: model.session != nil) {
            await model.loadAccessibilityState()
        }
        .disabled(model.session == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
    }

    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, 12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(symbol: String, title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 36)
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    private func toggle(_ setting: AccessibilitySetting) -> some View {
        Toggle(isOn: Binding(
            get: { model.isOn(setting) },
            set: { _ in
                Task {
                    let enabled = !model.isOn(setting)
                    await model.syncSettings { await $0.applyAccessibility(setting, enabled: enabled) }
                }
            }
        )) {
            Text(setting.title)
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .help(setting.help)
    }

    /// 画面の上に描くものと、自動の更新・監査の切り替え（スイッチ 1 行）。
    private func overlayRow(symbol: String, title: LocalizedStringKey, _ keyPath: WritableKeyPath<OverlaySettings, Bool>) -> some View {
        row(symbol: symbol, title: title) {
            Toggle(title, isOn: Binding(get: { model.settings[keyPath: keyPath] }, set: { model.settings[keyPath: keyPath] = $0; model.syncOverlay(keyPath) }))
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private var appearanceSwitch: some View {
        Toggle("Dark Mode", isOn: Binding(
            get: { model.isDarkAppearance },
            set: { dark in
                if dark != model.isDarkAppearance {
                    Task { await model.syncSettings { await $0.applyAppearance(dark: dark) } }
                }
            }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .help("Switch the simulator between light and dark appearance")
    }

    private var textSizeSlider: some View {
        let steps = AXSimCore.ContentSizeCategory.allCases
        let current = steps.firstIndex(of: model.contentSize ?? .large) ?? 3
        return HStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { Double(current) },
                    set: { value in
                        let index = min(max(Int(value.rounded()), 0), steps.count - 1)
                        if index != current {
                            Task { await model.syncSettings { await $0.applyContentSize(steps[index]) } }
                        }
                    }
                ),
                in: 0...Double(steps.count - 1),
                step: 1
            )
            .labelsHidden()
            .frame(width: 130)
            Text(steps[current].shortName)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
        .help("Change the simulator’s text size (⌘+ / ⌘−). L is the default.")
    }

    private var volumeSlider: some View {
        let steps = AppModel.volumeSteps
        return HStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { Double(model.volumeLevel) },
                    set: { value in
                        let level = min(max(Int(value.rounded()), 0), steps)
                        if level != model.volumeLevel {
                            model.setVolume(to: level)
                            model.syncVolume(to: level)
                        }
                    }
                ),
                in: 0...Double(steps),
                step: 1
            )
            .labelsHidden()
            .frame(width: 130)
            Text(verbatim: "\(model.volumeLevel * 100 / steps)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .help("Press the simulator’s volume buttons. The level is counted from the presses.")
    }
}

/// カメラと位置情報の行。
extension SettingsListView {
    private var cameraGroup: some View {
        group {
            row(symbol: "camera", title: "Camera") { cameraMenu }
            if model.camera.source == .mac {
                Text("The Mac camera starts only while an app is using the camera.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
    }

    private var cameraMenu: some View {
        Menu {
            Button("Mac Camera") { Task { await model.applyCameraEverywhere(.mac) } }
                .disabled(model.camera.macCameras.isEmpty)
            Button("Sample Video") { Task { await model.applyCameraEverywhere(.sampleVideo) } }
            Button("Choose Video…") { chooseVideo() }
            Button("3D Room") { Task { await model.applyCameraEverywhere(.room) } }
            Divider()
            Button("None") { Task { await model.applyCameraEverywhere(.off) } }
        } label: {
            Text(cameraTitle)
        }
        .fixedSize()
        .help("Choose what the simulator’s camera shows: a looping video, this Mac’s camera, or a 3D room")
    }

    private var cameraTitle: LocalizedStringKey {
        switch model.camera.source {
        case .off: "None"
        case .sampleVideo: "Sample Video"
        case .video: "Video"
        case .mac: "Mac Camera"
        case .room: "3D Room"
        }
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.applyCameraEverywhere(.video(url)) }
    }

    /// 3D の部屋の中を歩く。長押しで進み続ける。
    private var locationMenu: some View {
        Menu {
            Button("None") { Task { await model.syncSettings { await $0.applyLocation(nil) } } }
            Button("This Mac") {
                Task {
                    guard let coordinate = await model.macCoordinate() else { return }
                    await model.syncSettings { await $0.applyLocation(.coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)) }
                }
            }
            Divider()
            ForEach(SimulatedLocation.presets, id: \.title) { preset in
                Button(preset.title) { Task { await model.syncSettings { await $0.applyLocation(preset.location) } } }
            }
            if !library.locations.isEmpty {
                Divider()
                ForEach(library.locations) { saved in
                    Button(saved.name) {
                        Task { await model.syncSettings { await $0.applyLocation(.coordinate(latitude: saved.latitude, longitude: saved.longitude)) } }
                    }
                }
            }
            if !library.routes.isEmpty {
                Divider()
                Section("Routes") {
                    ForEach(library.routes) { route in
                        Button(route.name) { Task { await model.syncSettings { $0.playRoute(route) } } }
                            .disabled(route.points.count < 2)
                    }
                }
            }
            Divider()
            Button("Edit Locations & Routes…") { showsLocationEditor = true }
        } label: {
            Text(locationTitle)
        }
        .fixedSize()
        .help("Give the simulator a fake location, or play a route")
        .sheet(isPresented: $showsLocationEditor) {
            LocationEditor(model: model, library: library)
        }
    }

    private var locationTitle: LocalizedStringKey {
        if let route = model.playingRoute {
            return "Route: \(route.name)"
        }
        guard let location = model.simulatedLocation else { return "None" }
        if let preset = SimulatedLocation.presets.first(where: { $0.location == location }) {
            return LocalizedStringKey(preset.title)
        }
        if case let .coordinate(latitude, longitude) = location,
           let saved = library.locations.first(where: { $0.latitude == latitude && $0.longitude == longitude }) {
            return LocalizedStringKey(saved.name)
        }
        return "This Mac"
    }
}

/// 押している間、繰り返し動かすボタン。
struct RepeatButton: View {
    let symbol: String
    var size = CGSize(width: 26, height: 24)
    let action: () -> Void
    @State private var timer: Timer?

    var body: some View {
        Image(systemName: symbol)
            .frame(width: size.width, height: size.height)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard timer == nil else { return }
                    action()
                    timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in action() }
                }
                .onEnded { _ in
                    timer?.invalidate()
                    timer = nil
                }
            )
    }
}
