// 傾けるとボールが転がるアプリ。CoreMotion をふつうに使うだけで、Simulator 用のコードは無い。
import CoreMotion
import SwiftUI

@main
struct BallApp: App {
    @State private var tab = CommandLine.arguments.contains("-camera") ? 1 : 0
    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("ボール", systemImage: "circle.fill", value: 0) { BallView() }
                Tab("カメラ", systemImage: "camera.fill", value: 1) { CameraScreen() }
            }
        }
    }
}

@Observable
final class Table {
    let manager = CMMotionManager()
    var position = CGPoint(x: 0.5, y: 0.5)
    var velocity = CGVector.zero
    var motion: CMDeviceMotion?
    var log: FileHandle?

    func start() {
        guard !manager.isDeviceMotionActive, manager.isDeviceMotionAvailable else { return }
        if CommandLine.arguments.contains("-log") { openLog() }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.motion = motion
            self.step(motion.gravity, by: 1.0 / 60)
            if let log = self.log {
                let g = motion.gravity, a = motion.attitude, r = motion.rotationRate, u = motion.userAcceleration
                let values = [Date().timeIntervalSince1970 * 1000, motion.timestamp, g.x, g.y, g.z, a.pitch, a.roll, a.yaw, r.x, r.y, r.z, u.x, u.y, u.z, position.x, position.y]
                log.write(Data((values.map { "\($0)" }.joined(separator: ",") + "\n").utf8))
            }
        }
    }

    /// 幅と高さをどちらも 1 とした台の上を転がす。端で跳ね返る
    private func step(_ gravity: CMAcceleration, by dt: Double) {
        velocity.dx = (velocity.dx + gravity.x * 3.2 * dt) * 0.985
        velocity.dy = (velocity.dy - gravity.y * 1.6 * dt) * 0.985
        position.x += velocity.dx * dt
        position.y += velocity.dy * dt
        if position.x < 0 || position.x > 1 { position.x = min(max(position.x, 0), 1); velocity.dx *= -0.45 }
        if position.y < 0 || position.y > 1 { position.y = min(max(position.y, 0), 1); velocity.dy *= -0.45 }
    }

    private func openLog() {
        let url = URL.documentsDirectory.appending(path: "motion.csv")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        log = try? FileHandle(forWritingTo: url)
    }
}

struct BallView: View {
    @State private var table = Table()
    private let size = 84.0

    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.95, blue: 0.91).ignoresSafeArea()
            if table.manager.isDeviceMotionAvailable {
                GeometryReader { proxy in
                    Circle()
                        .fill(.orange.gradient)
                        .frame(width: size, height: size)
                        .shadow(radius: 8, y: 5)
                        .position(x: size / 2 + table.position.x * (proxy.size.width - size), y: size / 2 + table.position.y * (proxy.size.height - size))
                }
                VStack {
                    Spacer()
                    if let motion = table.motion {
                        Text("左右 \(motion.gravity.x, format: .number.precision(.fractionLength(2)))　上下 \(motion.gravity.y, format: .number.precision(.fractionLength(2)))")
                            .font(.title3.monospacedDigit())
                            .foregroundStyle(.black)
                    }
                }
                .padding(.bottom, 24)
            } else {
                Text("この端末には\nモーションセンサーがありません")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
            }
        }
        .onAppear { table.start() }
    }
}
