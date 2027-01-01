import AXSimCore
import SwiftUI

/// VoiceOver のキャプションパネルにあたる帯。カーソルのある要素の読み上げ文を大きく出し、移動と実行のボタンを置く。
struct CaptionBar: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            mainRow
            if model.isSimulatorVoiceOverOn {
                gestureRow
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 76)
        .background(Color(red: 0.11, green: 0.11, blue: 0.12))
        .environment(\.colorScheme, .dark)
    }

    /// 幅が足りないときは、読み上げ文を下の段へ回す。
    private var mainRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                controls
                caption
                    .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                badges
                position
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    controls
                    Spacer(minLength: 0)
                    badges
                    position
                }
                caption
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var badges: some View {
        if model.forwardsKeyboard {
            Label("Typing to Simulator", systemImage: "keyboard")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(.white.opacity(0.15)))
                .foregroundStyle(.white)
                .fixedSize()
                .help("A text field in the simulator is being edited, so the keys you press go to it. Arrow keys move the text cursor instead of the VoiceOver cursor.")
        }
        if model.isSimulatorVoiceOverOn {
            voiceOverBadge(showsTitle: true)
                .help("The real VoiceOver is running in the simulator. The purple frame is its cursor.")
        }
    }

    private var position: some View {
        Text(positionText)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
            .fixedSize()
            .accessibilityLabel(positionAccessibilityText)
    }

    /// 本物の VoiceOver に送る指のジェスチャー。VoiceOver を入れているあいだ、ほかの場所をタップしても残る。
    /// 幅が足りないときは、名前を畳んでアイコンだけにし、それでも入らなければ折り返す。
    private var gestureRow: some View {
        ViewThatFits(in: .horizontal) {
            gestureButtons
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 6)], alignment: .leading, spacing: 6) {
                gestureIcons
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.session == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("VoiceOver Gestures")
    }

    private var gestureButtons: some View {
        HStack(spacing: 6) {
            Label("VoiceOver Gestures", systemImage: "hand.draw")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize()
            ForEach(VoiceOverGesture.allCases, id: \.self) { gesture in
                Button { model.perform(gesture) } label: {
                    Label(gesture.title, systemImage: gesture.symbol).fixedSize()
                }
                .help(gesture.fingerDescription)
            }
        }
    }

    private var gestureIcons: some View {
        ForEach(VoiceOverGesture.allCases, id: \.self) { gesture in
            Button { model.perform(gesture) } label: {
                Label(gesture.title, systemImage: gesture.symbol).labelStyle(.iconOnly)
            }
            .help(gesture.fingerDescription)
        }
    }

    private func voiceOverBadge(showsTitle: Bool) -> some View {
        Group {
            if showsTitle {
                Label("VoiceOver On", systemImage: "accessibility")
            } else {
                Label("VoiceOver On", systemImage: "accessibility").labelStyle(.iconOnly)
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Palette.liveFocus.opacity(0.35)))
        .foregroundStyle(.white)
        .fixedSize()
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let node = model.focusedNode {
                let utterance = model.utterance(for: node)
                Text(utterance.mainText.isEmpty ? String(localized: "(silent — VoiceOver reads nothing)") : utterance.mainText)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(utterance.mainText.isEmpty ? .orange : .white)
                    .textSelection(.enabled)
                    .lineLimit(3)
                if let hint = utterance.hintText {
                    Text(hint)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(2)
                }
                if let next = model.nextNode {
                    let nextText = model.utterance(for: next).mainText
                    Label {
                        Text("Next: \(nextText.isEmpty ? String(localized: "(silent)") : nextText)")
                    } icon: {
                        Image(systemName: "arrow.right")
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.next)
                    .lineLimit(1)
                }
            } else if !model.stops.isEmpty {
                Text("Select an element to read it here")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                Text(model.session == nil ? "Choose a running simulator" : "No accessibility elements on screen")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { model.movePrevious() } label: {
                Label("Previous", systemImage: "chevron.left")
            }
            Button { model.moveNext() } label: {
                Label("Next", systemImage: "chevron.right")
            }
            Button { model.activateFocused() } label: {
                Label("Activate", systemImage: "hand.tap")
            }
            .help("Same as double-tapping with VoiceOver (Space)")
            .disabled(model.focusedNode == nil)
            Button { model.escape() } label: {
                Label("Back", systemImage: "arrow.uturn.backward")
            }
            .help("Same as the two-finger scrub gesture (Esc)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(model.stops.isEmpty)
    }

    private var positionText: String {
        guard let index = model.focusedIndex else { return "– / \(model.stops.count)" }
        return "\(index + 1) / \(model.stops.count)"
    }

    private var positionAccessibilityText: String {
        guard let index = model.focusedIndex else { return "" }
        return String(localized: "Element \(index + 1) of \(model.stops.count)")
    }
}
