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
    var syncsSettings = false {
        didSet { installSettingsPeers() }
    }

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

    /// 1 段に並べる台数。2 台は横に 2 つ、3 台からは 2 段に分け、上の段を多めにする
    /// （3 台は 2+1、4 台は 2+2、5 台は 3+2、6 台は 3+3、7 台は 4+3、8 台は 4+4）。
    var columns: Int {
        panes.count <= 2 ? panes.count : (panes.count + 1) / 2
    }

    /// グリッドの段ごとの画面。
    var rows: [[AppModel]] {
        let size = max(columns, 1)
        return stride(from: 0, to: panes.count, by: size).map { Array(panes[$0..<min($0 + size, panes.count)]) }
    }

    /// ドラッグで並べ替える。`udid` の画面を、`target` の画面の位置へ動かす。
    func move(udid: String, before target: AppModel) {
        guard let from = panes.firstIndex(where: { $0.selectedDevice?.udid == udid }),
              let to = panes.firstIndex(where: { $0 === target }), from != to else { return }
        let pane = panes.remove(at: from)
        panes.insert(pane, at: to)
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
