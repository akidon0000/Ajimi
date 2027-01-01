import AXSimCore
import SwiftUI

/// VoiceOver の止まる要素の枠、番号、次の要素、警告の印を画面に重ねる。
struct OverlayView: View {
    let model: AppModel
    let scale: CGFloat

    var body: some View {
        Canvas { context, _ in
            let stops = model.stops
            let settings = model.settings
            let issueIDs = Dictionary(grouping: model.allIssues.filter { $0.elementID != nil }, by: { $0.elementID ?? "" })

            if settings.showPath, stops.count > 1 {
                drawPath(context: context, stops: stops)
            }
            for (index, node) in stops.enumerated() {
                let rect = scaled(node.frame)
                if settings.showFrames {
                    context.stroke(Path(rect), with: .color(Palette.frame), lineWidth: 1)
                }
                if settings.showNumbers {
                    drawBadge(context: context, text: "\(index + 1)", at: rect.origin, fill: Palette.badge)
                }
                if settings.showIssues, let issues = issueIDs[node.id], let worst = issues.map(\.severity).min() {
                    drawIssueMarker(context: context, severity: worst, rect: rect)
                }
                if model.snapshot?.isAssistiveFocused(node) == true {
                    context.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 6), with: .color(Palette.liveFocus), lineWidth: 3)
                }
            }
            if settings.showNext, let next = model.nextNode {
                let rect = scaled(next.frame).insetBy(dx: -2, dy: -2)
                context.stroke(
                    Path(roundedRect: rect, cornerRadius: 5),
                    with: .color(Palette.next),
                    style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                )
                drawBadge(context: context, text: String(localized: "Next"), at: CGPoint(x: rect.maxX, y: rect.maxY), fill: Palette.next, anchor: .bottomTrailing)
            }
            if let focused = model.focusedNode {
                drawCursor(context: context, rect: scaled(focused.frame))
            }
        }
    }

    private func scaled(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    /// VoiceOver のカーソルと同じ、黒と白の二重の角丸の枠。
    private func drawCursor(context: GraphicsContext, rect: CGRect) {
        let outer = rect.insetBy(dx: -4, dy: -4)
        context.stroke(Path(roundedRect: outer, cornerRadius: 8), with: .color(.black), lineWidth: 4)
        context.stroke(Path(roundedRect: outer.insetBy(dx: 2.5, dy: 2.5), cornerRadius: 6), with: .color(.white), lineWidth: 2)
    }

    private func drawPath(context: GraphicsContext, stops: [AXNode]) {
        var path = Path()
        let points = stops.map { CGPoint(x: $0.frame.midX * scale, y: $0.frame.midY * scale) }
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        context.stroke(path, with: .color(Palette.path), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [3, 3]))
        for (start, end) in zip(points, points.dropFirst()) {
            drawArrowHead(context: context, from: start, to: end)
        }
    }

    private func drawArrowHead(context: GraphicsContext, from start: CGPoint, to end: CGPoint) {
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let size: CGFloat = 6
        var head = Path()
        head.move(to: CGPoint(x: mid.x + cos(angle) * size, y: mid.y + sin(angle) * size))
        head.addLine(to: CGPoint(x: mid.x + cos(angle + 2.5) * size, y: mid.y + sin(angle + 2.5) * size))
        head.addLine(to: CGPoint(x: mid.x + cos(angle - 2.5) * size, y: mid.y + sin(angle - 2.5) * size))
        head.closeSubpath()
        context.fill(head, with: .color(Palette.path))
    }

    private func drawBadge(context: GraphicsContext, text: String, at point: CGPoint, fill: Color, anchor: UnitPoint = .center) {
        let label = context.resolve(Text(text).font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white))
        let size = label.measure(in: CGSize(width: 200, height: 40))
        let width = max(size.width + 8, size.height + 4)
        let height = size.height + 3
        var origin = CGPoint(x: point.x - width / 2, y: point.y - height / 2)
        if anchor == .bottomTrailing {
            origin = CGPoint(x: point.x - width, y: point.y + 2)
        }
        let rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(fill))
        context.draw(label, at: CGPoint(x: rect.midX, y: rect.midY))
    }

    private func drawIssueMarker(context: GraphicsContext, severity: AuditIssue.Severity, rect: CGRect) {
        let color = Palette.color(for: severity)
        context.stroke(Path(rect.insetBy(dx: -1, dy: -1)), with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
        let center = CGPoint(x: rect.maxX, y: rect.minY)
        let circle = CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14)
        context.fill(Path(ellipseIn: circle), with: .color(color))
        let mark = context.resolve(Text("!").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white))
        context.draw(mark, at: center)
    }
}

/// 重ねる色。システムの色に合わせつつ、画面の色に埋もれにくいものを選んでいる。
enum Palette {
    static let frame = Color.blue.opacity(0.55)
    static let badge = Color.blue
    static let next = Color.orange
    static let path = Color.purple.opacity(0.7)
    static let liveFocus = Color.purple

    static func color(for severity: AuditIssue.Severity) -> Color {
        switch severity {
        case .error: .red
        case .warning: .orange
        case .info: .teal
        }
    }
}
