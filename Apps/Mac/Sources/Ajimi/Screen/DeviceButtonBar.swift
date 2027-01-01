import SwiftUI

/// 画面の下の、ホーム・スクリーンショット・録画。Device Hub と同じく、アイコンだけを丸いカプセルに並べる。
/// ロックのボタンは置かない（⌘L で押せる）。
struct DeviceButtonBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            item(title: "Home", symbol: "circle.grid.3x3.fill", help: "Press the Home button (⇧⌘H)") {
                model.press(.home)
            }
            item(title: "Screenshot", symbol: "camera.viewfinder", help: "Save a screenshot of the simulator to the Desktop (⌘S)") {
                Task { await model.takeScreenshot() }
            }
            item(
                title: model.isRecording ? "Stop" : "Record",
                symbol: model.isRecording ? "stop.circle.fill" : "record.circle",
                tint: model.isRecording ? .red : nil,
                help: "Record the simulator screen to a video on the Desktop (⌥⌘R)"
            ) {
                Task { await model.toggleRecording() }
            }
            if model.isFoldable {
                Divider().frame(height: 18).padding(.horizontal, 4)
                hinge
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.1)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .padding(.vertical, 6)
        .disabled(model.session == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Device Buttons")
    }

    /// iPhone Duo の開閉。両端のボタンは、閉じきる、開ききる。
    private var hinge: some View {
        HStack(spacing: 0) {
            item(title: "Close", symbol: "rectangle.portrait", help: "Close iPhone Duo") { model.swingHinge(to: 0) }
            Slider(value: Binding(get: { model.hingeAngle }, set: { angle in
                model.hingeSwing?.cancel()
                model.setHinge(angle)
            }), in: 0...180)
                .controlSize(.small)
                .frame(minWidth: 40, idealWidth: 96, maxWidth: 96)
                .help("Open or close iPhone Duo")
                .accessibilityLabel("Hinge Angle")
                .accessibilityValue("\(Int(model.hingeAngle))°")
            item(title: "Open", symbol: "rectangle.split.2x1", help: "Open iPhone Duo") { model.swingHinge(to: 180) }
        }
    }

    private func item(
        title: LocalizedStringKey,
        symbol: String,
        tint: Color? = nil,
        help: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(tint ?? Color.primary)
                .frame(width: 40, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
    }
}
