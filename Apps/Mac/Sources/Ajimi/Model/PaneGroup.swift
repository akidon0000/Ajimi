import Observation

/// 1 つの窓に並べる画面の組。端末ごとに AppModel を持ち、最大 8 台まで、2 段のグリッドに並べる。
/// 先頭が窓の「主」の画面（窓の値と窓の復元に使う）。ツールバーとインスペクターは、いま触っている画面（active）に向く。
@MainActor
@Observable
final class PaneGroup {
    static let maxPanes = 8

    private(set) var panes: [AppModel]
    private(set) var active: AppModel
    /// 操作を、並べた全画面に同じように送るか（タップ・スワイプ・ボタン・キー・音量）。
    var syncsInput = false {
        didSet { installMirrors() }
    }

    /// 設定（ダークモード、文字サイズ、アクセシビリティ、位置情報、カメラ、音量、表示のスイッチ）を、並べた全画面に同じ値で入れるか。
    /// 入れたときは、まず、いま選んでいる画面の設定にほかの画面を揃える。
    var syncsSettings = false {
        didSet {
            installSettingsPeers()
            guard syncsSettings != oldValue else { return }
            settingsAdoption?.cancel()
            settingsAdoption = syncsSettings ? Task { await adoptActiveSettings() } : nil
        }
    }

    @ObservationIgnored private var settingsAdoption: Task<Void, Never>?

    @ObservationIgnored private var isForwarding = false

    init() {
        let first = AppModel()
        panes = [first]
        active = first
    }

    /// 同期を入れている間、各画面の操作を、ほかの画面へ送るようにする。
    private func installMirrors() {
        for pane in panes {
            pane.inputMirror = syncsInput ? { [weak self, weak pane] input in
                guard let self, let pane else { return }
                self.forward(input, from: pane)
            } : nil
        }
    }

    private func installSettingsPeers() {
        for pane in panes {
            pane.settingsPeers = syncsSettings ? { [weak self] in self?.panes ?? [] } : nil
        }
    }

    private func adoptActiveSettings() async {
        let source = active
        guard source.session != nil else { return }
        await source.loadAccessibilityState()
        await source.loadContentSize()
        await withTaskGroup(of: Void.self) { tasks in
            for pane in panes where pane !== source {
                tasks.addTask { await pane.adoptSettings(of: source) }
            }
        }
    }

    private func forward(_ input: MirroredInput, from origin: AppModel) {
        // 送った先の画面がまた送り返さないよう、送っている間は受けない
        guard syncsInput, !isForwarding else { return }
        isForwarding = true
        defer { isForwarding = false }
        for pane in panes where pane !== origin {
            pane.applyMirrored(input)
        }
    }

    var lead: AppModel {
        panes[0]
    }

    var isMultiple: Bool {
        panes.count > 1
    }

    /// 元の並び `order` から、`pane` と `index` の位置の画面を入れ替えた並びにする。
    func arrange(_ order: [AppModel], moving pane: AppModel, to index: Int) {
        // つかんでいる間に画面が増減したら、並べ替えない
        guard order.count == panes.count, order.allSatisfy({ item in panes.contains { $0 === item } }),
              order.indices.contains(index), let from = order.firstIndex(where: { $0 === pane }) else { return }
        var next = order
        next.swapAt(from, index)
        panes = next
    }

    func isShowing(_ udid: String) -> Bool {
        panes.contains { $0.selectedDevice?.udid == udid }
    }

    func activate(_ pane: AppModel) {
        guard panes.contains(where: { $0 === pane }) else { return }
        active = pane
    }

    /// ふつうに選んだとき。すでに並んでいればその画面に移り、無ければ、いま触っている画面をその端末に切り替える。
    func show(udid: String) {
        if let pane = panes.first(where: { $0.selectedDevice?.udid == udid }) {
            active = pane
        } else {
            active.select(udid: udid)
        }
    }

    /// ⌘ を押して選んだとき。並べる・外すを切り替える。最大 8 台まで。
    func toggle(udid: String) {
        if let pane = panes.first(where: { $0.selectedDevice?.udid == udid }) {
            remove(pane)
            return
        }
        guard panes.count < Self.maxPanes else {
            active.notice = String(localized: "You can show up to \(Self.maxPanes) simulators at once.")
            return
        }
        let pane = AppModel(preferredUDID: udid)
        pane.remembersSelection = false
        panes.append(pane)
        installMirrors()
        installSettingsPeers()
        // 足した画面を操作の相手にはしない。接続の途中の知らせで、下の帯が出入りして画面が動くため
        pane.start()
    }

    /// 画面を 1 つ外す。最後の 1 つは外せない。
    func remove(_ pane: AppModel) {
        guard panes.count > 1, let index = panes.firstIndex(where: { $0 === pane }) else { return }
        panes.remove(at: index)
        pane.inputMirror = nil
        pane.settingsPeers = nil
        pane.stop()
        if active === pane {
            active = panes[min(index, panes.count - 1)]
        }
    }

    func stopAll() {
        for pane in panes {
            pane.stop()
        }
    }
}
