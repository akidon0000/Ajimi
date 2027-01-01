import SwiftUI

/// 開いている途中を見せる小皿。中身が満ちていき、スプーンがかき混ぜる
struct Dish: View, Animatable {
    /// 満ちた割合（0〜1）
    var fraction: Double
    /// 笑顔の度合い（0〜1）。1 でかき混ぜるのをやめる
    var smile: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(fraction, smile) }
        set { (fraction, smile) = (newValue.first, newValue.second) }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || smile >= 1)) { context in
            let angle = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * 2.6
            Canvas { canvas, size in
                // 皿は 200 四方。柄の先が皿からはみ出すので、まわりに余白を取る
                canvas.scaleBy(x: size.width / 224, y: size.height / 224)
                canvas.translateBy(x: 12, y: 12)
                drawPlate(canvas)
                drawSpoon(canvas, angle: angle)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
        .accessibilityHidden(true)
    }

    private func drawPlate(_ canvas: GraphicsContext) {
        canvas.fill(circle(97), with: .color(.glaze))
        canvas.stroke(circle(95.5), with: .color(.glazeEdge), lineWidth: 1.5)
        canvas.fill(circle(76), with: .color(.glazeDeep))
        let glint = Path { $0.addArc(center: Self.center, radius: 74, startAngle: .degrees(209), endAngle: .degrees(257), clockwise: false) }
        canvas.stroke(glint, with: .color(.glazeEdge), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        let level = 30 + 44 * fraction
        canvas.fill(circle(level), with: .color(.ajimi))
        canvas.stroke(circle(level - 5), with: .color(.white.opacity(0.22)), lineWidth: 1.6)
    }

    private func drawSpoon(_ canvas: GraphicsContext, angle: Double) {
        var spoon = canvas
        let orbit = 9 * (1 - smile)
        spoon.translateBy(x: 100 + cos(angle) * orbit, y: 100 + sin(angle) * orbit)
        spoon.rotate(by: .degrees(-45))
        spoon.scaleBy(x: 0.2, y: 0.2)
        spoon.fill(Self.spoon.offsetBy(dx: -6, dy: 227), with: .color(.black.opacity(0.3)))
        spoon.fill(Self.spoon.offsetBy(dx: 0, dy: 205), with: .color(.cream))
        spoon.rotate(by: .degrees(45))
        let face = Path {
            for x in [-58.0, 58] {
                $0.move(to: CGPoint(x: x, y: -24))
                $0.addLine(to: CGPoint(x: x, y: -14))
            }
            let (width, top) = (26 + 24 * smile, 40 - 2 * smile)
            $0.move(to: CGPoint(x: -width, y: top))
            $0.addQuadCurve(to: CGPoint(x: width, y: top), control: CGPoint(x: 0, y: 62 + 30 * smile))
        }
        spoon.stroke(face, with: .color(.ajimi), style: StrokeStyle(lineWidth: 30, lineCap: .round))
    }

    private static let center = CGPoint(x: 100, y: 100)
    private func circle(_ radius: Double) -> Path { Path(ellipseIn: CGRect(x: 100 - radius, y: 100 - radius, width: radius * 2, height: radius * 2)) }

    /// アイコンと同じ形（Docs/images/app-icon.svg）
    private static let spoon = Path { path in
        func curve(_ a: (Double, Double), _ b: (Double, Double), _ end: (Double, Double)) {
            path.addCurve(to: CGPoint(x: end.0, y: end.1), control1: CGPoint(x: a.0, y: a.1), control2: CGPoint(x: b.0, y: b.1))
        }
        path.move(to: CGPoint(x: 0, y: -430))
        curve((88, -430), (168, -318), (168, -196))
        curve((168, -92), (104, -40), (62, -6))
        curve((40, 14), (36, 50), (38, 96))
        path.addLine(to: CGPoint(x: 60, y: 352))
        curve((64, 402), (36, 430), (0, 430))
        curve((-36, 430), (-64, 402), (-60, 352))
        path.addLine(to: CGPoint(x: -38, y: 96))
        curve((-36, 50), (-40, 14), (-62, -6))
        curve((-104, -40), (-168, -92), (-168, -196))
        curve((-168, -318), (-88, -430), (0, -430))
        path.closeSubpath()
    }
}

/// 皿と、その下の題名
struct LaunchView: View {
    let launch: Launch
    /// ほかのアプリの上に浮かぶときは、字の下にすりガラスを敷く
    var isFloating = false

    var body: some View {
        VStack(spacing: 4) {
            Dish(fraction: launch.fraction, smile: launch.isFinished ? 1 : 0)
                .frame(width: 152, height: 152)
                .animation(.easeOut(duration: launch.pace), value: launch.fraction)
                .animation(.spring(duration: 0.4, bounce: 0.3), value: launch.isFinished)
            VStack(spacing: 1) {
                Text(launch.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                if !launch.isFinished { Text(launch.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background { if isFloating { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial) } }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    /// アイコンの地の色
    static let ajimi = Color(red: 0xF4 / 255, green: 0x65 / 255, blue: 0x2B / 255)
    fileprivate static let cream = Color(red: 1, green: 0xF6 / 255, blue: 0xE6 / 255)
    fileprivate static let glaze = Color(red: 0x20 / 255, green: 0x1E / 255, blue: 0x1B / 255)
    fileprivate static let glazeDeep = Color(red: 0x14 / 255, green: 0x13 / 255, blue: 0x11 / 255)
    fileprivate static let glazeEdge = Color(red: 0x5B / 255, green: 0x55 / 255, blue: 0x4C / 255)
}
