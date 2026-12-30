import SwiftUI

struct SignInView: View {
    let account: Account
    @State private var name = Account.sampleName
    @State private var password = Account.samplePassword

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                field("Name") {
                    TextField("Name", text: $name)
                        .autocorrectionDisabled()
                }
                field("Password") {
                    SecureField("Password", text: $password)
                }
                if let message = account.errorMessage {
                    Label {
                        Text(message)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .font(.subheadline)
                }
                Button {
                    account.signIn(name: name, password: password)
                } label: {
                    Text("Sign In")
                        .font(.headline)
                        .foregroundStyle(Theme.onColor)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.color, in: .rect(cornerRadius: 14))
                        .environment(\.colorScheme, .light)
                }
                Text("This is a demo account, already filled in. Don’t use your own password.")
                    .font(.footnote)
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            Header { EmptyView() }
        }
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content()
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        }
    }
}

#Preview {
    SignInView(account: Account())
}
