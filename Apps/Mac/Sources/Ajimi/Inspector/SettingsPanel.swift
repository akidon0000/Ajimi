import SwiftUI

/// 右側のインスペクターの「設定」。アクセシビリティと表示の設定を、Device Hub と同じ一覧で出す。
/// 3D の部屋の映像を選んでいるときは、下に十字キーを出す。
struct SettingsPanel: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            SettingsListView(model: model)
            if model.camera.source == .room {
                RoomPad(model: model)
            }
        }
    }
}
