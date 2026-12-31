import HidouzoKit
import SwiftUI

@main
struct HidouzoApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Hidouzo", id: "main") {
            ContentView(model: model)
                .onOpenURL { model.receive($0) }
                .task { await model.loadDevices() }
        }
        .windowResizability(.contentSize)
    }
}
