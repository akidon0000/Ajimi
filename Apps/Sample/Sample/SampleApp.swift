import SwiftUI

@main
struct SampleApp: App {
    @State private var account = Account()

    var body: some Scene {
        WindowGroup {
            if account.name == nil {
                SignInView(account: account)
            } else {
                DrawingView(account: account)
            }
        }
    }
}
