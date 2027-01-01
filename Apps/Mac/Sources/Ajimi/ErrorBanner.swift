import SwiftUI

/// うまくいかなかったことを知らせる帯。画面の上に重ねて出す（画面の大きさを変えない）。
struct ErrorBanner: View {
    let message: String
    /// 直すための操作（つなぎ直すなど）。あれば「閉じる」の前に出す。
    var action: (title: LocalizedStringKey, perform: () -> Void)?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text(message)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action.title, action: action.perform)
            }
            Button("Dismiss", action: dismiss)
                .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.yellow.opacity(0.18))
        }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }
}

/// 撮った・録ったなどの知らせ。画面の上に重ねて出し、6 秒で消える。
struct NoticeBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(message)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: dismiss)
                .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.green.opacity(0.15))
        }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .task(id: message) {
            try? await Task.sleep(for: .seconds(6))
            dismiss()
        }
    }
}
