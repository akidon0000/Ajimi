import SwiftUI

/// 「できること」の一覧。初めて開いたときと、ツールバーの ? から出す。
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What You Can Do with Ajimi")
                .font(.title2.bold())
                .padding([.horizontal, .top], 24)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 16) {
                    HelpRow(symbol: "hand.point.up.left", title: "Operate the simulator", detail: "Click to tap and drag to swipe. Scrolling with two fingers on the trackpad moves the screen as a finger would, and while a text field in the simulator is being edited, the keys you type go to it. Option-click or right-click moves the VoiceOver cursor to an element without touching it. Use the arrow keys to move between elements, Space to activate, and Esc to go back.")
                    HelpRow(symbol: "square.dashed", title: "See the VoiceOver order", detail: "Numbered frames show where VoiceOver stops when swiping. The black-and-white frame is the cursor and the orange dashed frame is the next element. The caption bar shows what VoiceOver reads.")
                    HelpRow(symbol: "accessibility", title: "Use the real VoiceOver", detail: "Turn on VoiceOver in Simulator in the panel on the right, then use the gesture buttons for flicks, double-taps, the two-finger scrub and the rotor.")
                    HelpRow(symbol: "exclamationmark.triangle", title: "Find accessibility issues", detail: "The Issues tab lists missing labels, small hit areas, low contrast and more. Check Large Text switches to a large text size and finds text that does not grow, is clipped or overlaps.")
                    HelpRow(symbol: "textformat.size", title: "Change how the simulator looks", detail: "Change the text size, light and dark mode, Increase Contrast, Bold Text and other accessibility settings in the panel on the right.")
                    HelpRow(symbol: "house", title: "Device buttons and capture", detail: "Volume, screenshots and screen recordings are in the panel on the right, and Home and Lock are below the screen. Files are saved to the Desktop.")
                    HelpRow(symbol: "externaldrive", title: "Look inside the app’s data", detail: "The Storage tab shows UserDefaults, Keychain items, SwiftData, Core Data and SQLite databases. Launch the app with the inspector agent to read the Keychain, live UserDefaults, Realm and the current view controller.")
                    HelpRow(symbol: "macwindow.on.rectangle", title: "Several simulators at once", detail: "Choose Open in New Window in the simulator menu to show another device side by side.")
                    HelpRow(symbol: "terminal", title: "Use it from Cursor or Claude Code", detail: "The MCP server axsim-mcp in the app bundle offers the same features to coding agents.")
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 620)
    }
}

struct HelpRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        GridRow {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
