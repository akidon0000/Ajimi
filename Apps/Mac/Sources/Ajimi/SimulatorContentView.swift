import AXSimCore
import SwiftUI

struct ContentView: View {
    let group: PaneGroup
    @Environment(PullRequestModel.self) var pullRequests
    /// ツールバーとインスペクターが向く画面（いま触っている画面）。
    var model: AppModel {
        group.active
    }

    @Environment(\.openSettings) private var openSettings
    @AppStorage("showsInspector") private var showsInspector = true
    @State var paneDrag: PaneDrag?
    @State var paneAreaSize = CGSize.zero
    @State private var showsHelp = false
    @State private var showsDeviceList = false
    @AppStorage("showsDeviceSidebar") private var showsSidebar = true
    /// 読み上げの帯を、シミュレーターの VoiceOver を使っていないときも出すか（アクセシビリティを確かめるとき）。
    @AppStorage("showsCaptionBar") private var showsCaptionBar = false

    /// 読み上げの帯は、シミュレーターの VoiceOver を入れているときと、確かめるために出したときだけ出す。
    /// ふだんの操作の画面は広く使う。
    private var isCaptionBarVisible: Bool {
        model.isSimulatorVoiceOverOn || showsCaptionBar
    }

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                DeviceSidebar(group: group) { showsDeviceList = true }
                Divider()
            }
            mainColumn
            // 右のパネルも、左のサイドバーと同じ階層に置く（上のタイトルの帯に重ならない）
            if showsInspector {
                Divider()
                InspectorView(model: model)
                    .frame(width: 400)
                    .background(.regularMaterial)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Inspector")
            }
        }
        .animation(.snappy, value: showsSidebar)
        .animation(.snappy, value: showsInspector)
        .sheet(isPresented: $showsHelp) {
            HelpView()
        }
        .sheet(isPresented: $showsDeviceList) {
            DeviceListView(model: model)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .toolbar { toolbar }
        // 端末の名前は一覧と画面の見出しにあるので、上には出さない。名前そのものは「ウインドウ」メニューで使う
        .toolbar(removing: .title)
        .navigationTitle(model.selectedDevice?.name ?? String(localized: "Ajimi"))
        .navigationSubtitle(subtitle)
        .task {
            group.lead.start()
            pullRequests.setup.start()
            #if DEBUG
            DebugRemote.paneGroup = group
            DebugRemote.pullRequests = pullRequests
            DebugRemote.install(model: group.lead)
            #endif
        }
    }

    private var mainColumn: some View {
        VStack(spacing: 0) {
            screenArea
                // 画面の側の最小幅。インスペクターを開いているときは、これに右の幅を足したものが窓の最小幅になる。
                // 並べる台数で変えない（変えると、チェックを入れるたびに窓の大きさが動く）
                .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                // 警告とお知らせは、画面の上に重ねて出す。間に挟むと、出入りのたびにシミュレーターの大きさが変わる
                .overlay(alignment: .top) { banners }
                .overlay { PullRequestOverlay(model: pullRequests) }
                .overlay { SetupOverlay(model: pullRequests.setup) }
            if isCaptionBarVisible {
                CaptionBar(model: model)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: isCaptionBarVisible)
    }

    /// 警告とお知らせ。画面の大きさを変えないよう、重ねて出す。
    private var banners: some View {
        VStack(spacing: 8) {
            if let message = model.errorMessage {
                ErrorBanner(message: message, action: reconnectAction) { model.errorMessage = nil }
            }
            if let notice = model.notice {
                NoticeBanner(message: notice) { model.notice = nil }
            }
        }
        .padding(10)
        .animation(nil, value: model.errorMessage)
        .animation(nil, value: model.notice)
    }

    /// ツリーが続けて取れないときに帯へ出す「つなぎ直す」。
    private var reconnectAction: (title: LocalizedStringKey, perform: () -> Void)? {
        guard model.isTreeUnavailable else { return nil }
        return ("Reconnect", { Task { await model.reconnectAccessibility() } })
    }

    /// 窓の見出しの下に、端末の OS と今の画面（アプリ・UIViewController）を出す。
    private var subtitle: String {
        var parts = [String]()
        if let runtime = model.selectedDevice?.runtimeName {
            parts.append(runtime)
        }
        if let info = model.screenInfo {
            if let app = info.bundleID ?? (info.appName.isEmpty ? nil : info.appName) {
                parts.append(app)
            }
            if let controller = info.visibleController {
                parts.append(controller.title.isEmpty ? controller.shortClassName : "\(controller.shortClassName)「\(controller.title)」")
            }
        }
        return parts.joined(separator: " · ")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                showsSidebar.toggle()
            } label: {
                Label("Simulators", systemImage: "sidebar.leading")
            }
            .help("Show or hide the simulator list")
        }
        // 見出しが無いと、ボタンが左に寄る
        ToolbarItem { Spacer() }
        ToolbarItemGroup {
            AppMenu(model: model)
            Button {
                Task { await model.refresh() }
            } label: {
                Label("Refresh", systemImage: model.isRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
            }
            .help("Reload the accessibility tree (⌘R)")
            Toggle(isOn: $showsCaptionBar) {
                Label("VoiceOver Bar", systemImage: "captions.bubble")
            }
            .help("Show the caption bar: what the cursor says, and the previous, next, activate and back buttons. It also shows while the simulator’s VoiceOver is on.")
            Button {
                openSettings()
            } label: {
                Label("About and Settings", systemImage: "gearshape")
            }
            .help("About Ajimi, the developer, the roadmap, support and licenses (⌘,)")
            Button {
                showsHelp = true
            } label: {
                Label("What You Can Do", systemImage: "questionmark.circle")
            }
            .help("Show what Ajimi can do")
            Button {
                showsInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
        }
    }
}
