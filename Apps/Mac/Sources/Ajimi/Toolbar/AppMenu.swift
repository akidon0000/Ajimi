import AXSimCore
import SwiftUI

/// アプリの起動。「Inject して起動」すると Keychain、UserDefaults の今の値、Realm が読める。
struct AppMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            if model.storage.userApps.isEmpty {
                Text("No apps installed by you")
            }
            ForEach(model.storage.userApps) { app in
                Menu(app.displayName) {
                    Button("Launch") { Task { await model.launch(app, withAgent: false) } }
                    Button("Launch with Injection") { Task { await model.launch(app, withAgent: true) } }
                        .help("Relaunches the app with a small inspector library so its Keychain and live UserDefaults can be read.")
                }
            }
            Divider()
            Button("Reload App List") { Task { await model.loadApps() } }
        } label: {
            Label("Apps", systemImage: "square.grid.2x2")
        }
        .help("Launch an app on the simulator")
        .disabled(model.session == nil)
    }
}
