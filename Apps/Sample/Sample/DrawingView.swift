import SwiftUI

struct DrawingView: View {
    let account: Account
    @State private var drawing = Drawing()
    @State private var ink = Ink.theme
    @State private var isDrawing = false

    var body: some View {
        VStack(spacing: 0) {
            Header(font: .title) {
                Button("Sign Out") {
                    drawing.clear()
                    account.signOut()
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            canvas
            palette
        }
    }

    private var canvas: some View {
        Canvas { context, _ in
            for stroke in drawing.strokes {
                context.stroke(path(stroke.points), with: .color(stroke.ink.color), style: .init(lineWidth: 12, lineCap: .round, lineJoin: .round))
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if isDrawing {
                        drawing.extend(to: value.location)
                    } else {
                        isDrawing = true
                        drawing.begin(ink, at: value.location)
                    }
                }
                .onEnded { _ in
                    isDrawing = false
                    drawing.save()
                }
        )
        .overlay {
            if drawing.strokes.isEmpty {
                Text("Draw with your finger, \(account.name ?? "")")
                    .foregroundStyle(.secondary)
                    .padding()
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel("Drawing")
    }

    private var palette: some View {
        HStack(spacing: 16) {
            ForEach(Ink.allCases, id: \.self) { choice in
                Button {
                    ink = choice
                } label: {
                    Circle()
                        .fill(choice.color)
                        .padding(6)
                        .overlay { if ink == choice { Circle().strokeBorder(.primary, lineWidth: 2.5) } }
                        .frame(width: 52, height: 52)
                }
                .accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(ink == choice ? .isSelected : [])
            }
        }
        .padding(.vertical, 12)
    }

    /// 点を中点でつなぎ、角のない線にする。1 点だけなら、丸い点になる
    private func path(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            path.addLine(to: last)
        }
    }
}

extension Ink {
    var color: Color {
        switch self {
        case .theme: Theme.color
        case .pink: Color(.systemPink)
        case .green: Color(.systemGreen)
        case .black: Color(.label)
        }
    }
}

#Preview {
    DrawingView(account: Account())
}
