import SwiftUI

/// 画面の上の帯。文言と色、どのコミットのアプリかを出す
struct Header<Accessory: View>: View {
    var font: Font = .largeTitle
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Theme.message)
                .font(font.bold())
            HStack {
                Text(BuildInfo.label)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                Spacer()
                accessory
            }
            .frame(minHeight: 44)
        }
        .foregroundStyle(Theme.onColor)
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.color, ignoresSafeAreaEdges: .top)
        // Dark Mode の明るい色だと、白い文字が読みにくい。帯はいつもライトの色にする
        .environment(\.colorScheme, .light)
    }
}

/// ビルドしたときに渡された、ブランチとコミット。Xcode から直接動かしたときは入らない
enum BuildInfo {
    static let label: String = {
        guard let branch = value("GitBranch"), let commit = value("GitCommit") else { return "Local build" }
        return "\(branch) · \(commit.prefix(7))"
    }()

    private static func value(_ key: String) -> String? {
        let value = Bundle.main.object(forInfoDictionaryKey: key) as? String
        return value?.isEmpty == false ? value : nil
    }
}
