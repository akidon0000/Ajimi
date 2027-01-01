import SwiftUI

/// 3D の部屋の映像を選んでいるときに、設定の下に出す十字キー。押し続けると動き続ける。
/// 上下が前後、左右が横への移動。角の 2 つが、左右への向きの回転。
struct RoomPad: View {
    let model: AppModel

    private let key = CGSize(width: 48, height: 40)

    var body: some View {
        VStack(spacing: 6) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    pad("arrow.turn.up.left", help: "Turn left") { model.camera.room.turn(by: -0.15) }
                    pad("arrow.up", help: "Forward") { model.camera.room.move(forward: 0.25, right: 0) }
                    pad("arrow.turn.up.right", help: "Turn right") { model.camera.room.turn(by: 0.15) }
                }
                GridRow {
                    pad("arrow.left", help: "Move left") { model.camera.room.move(forward: 0, right: -0.25) }
                    Color.clear.frame(width: key.width, height: key.height)
                    pad("arrow.right", help: "Move right") { model.camera.room.move(forward: 0, right: 0.25) }
                }
                GridRow {
                    Color.clear.frame(width: key.width, height: key.height)
                    pad("arrow.down", help: "Back") { model.camera.room.move(forward: -0.25, right: 0) }
                    Color.clear.frame(width: key.width, height: key.height)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera Move Pad")
    }

    private func pad(_ symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        RepeatButton(symbol: symbol, size: key, action: action)
            .help(help)
    }
}
