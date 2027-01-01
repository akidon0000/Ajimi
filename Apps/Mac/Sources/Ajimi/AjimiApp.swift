import AjimiKit
import SwiftUI

@main
struct AjimiApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Ajimi", id: "main") {
            ContentView(model: model)
                .onOpenURL { model.receive($0) }
                .task { await model.loadDevices() }
        }
        .windowResizability(.contentSize)
    }
}
