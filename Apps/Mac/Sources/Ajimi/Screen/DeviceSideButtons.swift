import AppKit
import AXSimCore
import SwiftUI

/// 側面のボタンの、いまの様子。絵（枠の後ろ）と、カーソルを受ける所（枠の前）で分け合う。
struct SideButtonState {
    var hovered: String?
    var pressed: String?
}

/// 端末の側面のボタン（電源、音量、アクションなど）の絵。枠の後ろに置く。
/// カーソルを合わせると枠から浮き上がり、押している間だけ押し込まれる。
struct DeviceSideButtons: View {
    let display: DeviceProfile.Display
    let scale: CGFloat
    let state: SideButtonState

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(display.sideButtons) { button in
                if let image = DeviceFrame.buttonImage(button, isSideways: display.isSideways) {
                    let isRaised = state.hovered == button.id && state.pressed != button.id
                    let frame = display.sideButtonFrame(button, imageSize: image.size, isRaised: isRaised)
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: frame.width * scale, height: frame.height * scale)
                        .brightness(isRaised ? 0.12 : 0)
                        .offset(x: frame.minX * scale, y: frame.minY * scale)
                        .animation(.spring(duration: 0.22, bounce: 0.35), value: state.hovered)
                        .animation(.easeOut(duration: 0.08), value: state.pressed)
                }
            }
        }
        .frame(width: display.bodySize.width * scale, height: display.bodySize.height * scale, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 側面のボタンの、カーソルとクリックを受ける所。枠の後ろでは受け取れないので、前に置く。
struct DeviceSideButtonAreas: View {
    let model: AppModel
    let display: DeviceProfile.Display
    let scale: CGFloat
    @Binding var state: SideButtonState

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(display.sideButtons) { button in
                if let image = DeviceFrame.buttonImage(button, isSideways: display.isSideways) {
                    area(for: button, frame: display.sideButtonArea(button, imageSize: image.size))
                }
            }
        }
        .frame(width: display.bodySize.width * scale, height: display.bodySize.height * scale, alignment: .topLeading)
    }

    private func area(for button: DeviceChrome.Button, frame: CGRect) -> some View {
        let title = title(of: button)
        return Color.clear
            .frame(width: frame.width * scale, height: frame.height * scale)
            .contentShape(.rect)
            .onHover { isInside in
                if isInside {
                    state.hovered = button.id
                } else if state.hovered == button.id {
                    state.hovered = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in press(button, true) }
                    .onEnded { _ in press(button, false) }
            )
            // 窓が後ろにあるときも、最初のクリックで押せるようにする（端末の画面と同じ）
            .allowsWindowActivationEvents(true)
            .onDisappear { press(button, false) }
            .help(title)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                press(button, true)
                Task {
                    try? await Task.sleep(for: .milliseconds(100))
                    press(button, false)
                }
            }
            .offset(x: frame.minX * scale, y: frame.minY * scale)
    }

    private func title(of button: DeviceChrome.Button) -> Text {
        switch button.id {
        case "power": Text("Side Button")
        case "volume-up": Text("Volume Up")
        case "volume-down": Text("Volume Down")
        case "action": Text("Action Button")
        case "mute": Text("Mute Switch")
        default: Text(button.title)
        }
    }

    /// 押した長さも、そのまま端末に伝わる。
    private func press(_ button: DeviceChrome.Button, _ down: Bool) {
        guard (state.pressed == button.id) != down else { return }
        state.pressed = down ? button.id : nil
        model.sendButton(usagePage: button.usagePage, usage: button.usage, down: down)
    }
}

private extension DeviceProfile.Display {
    var sideButtons: [DeviceChrome.Button] { chrome?.buttons.filter { !$0.isOnTop } ?? [] }

    func sideButtonFrame(_ button: DeviceChrome.Button, imageSize: CGSize, isRaised: Bool) -> CGRect {
        // 枠の定義は描かれる向きのままなので、横倒しの画面では、置いてから回す
        let native = isSideways ? CGSize(width: bodySize.height, height: bodySize.width) : bodySize
        let image = isSideways ? CGSize(width: imageSize.height, height: imageSize.width) : imageSize
        let frame = button.frame(imageSize: image, offset: isRaised ? button.rolloverOffset : button.offset, body: native)
        return isSideways ? SidewaysScreen(nativeSize: native).upright(frame) : frame
    }

    /// ふだんは端が少し見えるだけで狙いにくいので、枠の外へ広げる。画面には重ねない。
    func sideButtonArea(_ button: DeviceChrome.Button, imageSize: CGSize) -> CGRect {
        let area = sideButtonFrame(button, imageSize: imageSize, isRaised: false)
            .union(sideButtonFrame(button, imageSize: imageSize, isRaised: true)).insetBy(dx: -8, dy: -8)
        let screen = CGRect(x: insets.left, y: insets.top, width: pointSize.width, height: pointSize.height)
        guard area.intersects(screen) else { return area }
        if area.midX > screen.maxX { return CGRect(x: screen.maxX, y: area.minY, width: area.maxX - screen.maxX, height: area.height) }
        if area.midX < screen.minX { return CGRect(x: area.minX, y: area.minY, width: screen.minX - area.minX, height: area.height) }
        if area.midY < screen.midY { return CGRect(x: area.minX, y: area.minY, width: area.width, height: screen.minY - area.minY) }
        return CGRect(x: area.minX, y: screen.maxY, width: area.width, height: area.maxY - screen.maxY)
    }
}
