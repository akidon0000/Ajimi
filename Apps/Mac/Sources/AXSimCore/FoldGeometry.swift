import CoreGraphics
import simd

/// 本のように開く端末を、開き具合に合わせて描くための計算。
/// 右の本体は動かず、左のヒンジを軸に、表紙（表が外側の画面、裏が内側の左半分）が手前を通って左へ回る。
/// 座標は、描く場所の中央を原点にし、右、上、手前を正にする。
public struct FoldGeometry: Equatable, Sendable {
    /// 表紙の表、表紙の裏、動かない右の本体。
    public enum Face: Sendable {
        case coverFront
        case coverBack
        case base
    }

    /// 開き具合（0 = 閉じる、180 = 開ききる）。
    public var degrees: Double
    /// 閉じたときの大きさ。
    public var closedSize: CGSize
    /// 開いたときの大きさ。
    public var openSize: CGSize
    /// 片側の厚み。
    public var thickness: CGFloat

    public init(degrees: Double, closedSize: CGSize, openSize: CGSize, thickness: CGFloat) {
        self.degrees = min(max(degrees, 0), 180)
        self.closedSize = closedSize
        self.openSize = openSize
        self.thickness = thickness
    }

    public var radians: CGFloat {
        CGFloat(degrees) * .pi / 180
    }

    private var halfWidth: CGFloat {
        openSize.width / 2
    }

    public var coverFace: Face {
        degrees < 90 ? .coverFront : .coverBack
    }

    /// 見る人までの距離。近いほど、手前に来た表紙が大きく見える。
    public var distance: CGFloat {
        openSize.width * 4
    }

    /// 途中だけ、少し見下ろす。真正面からでは、厚みが見えない。
    public var tilt: CGFloat {
        sin(radians) * 14 * .pi / 180
    }

    /// ヒンジの横の位置。見えている部分がいつも中央に来るように動かす。
    public var hingeX: CGFloat {
        let right = max(halfWidth, closedSize.width * cos(radians))
        let left = max(0, -halfWidth * cos(radians))
        return (left - right) / 2
    }

    /// 全体を奥へずらす量。閉じたときは表紙の表が、開いたときは内側の画面が、ちょうど手前の面に来る。
    public var recess: CGFloat {
        thickness * max(0, cos(radians))
    }

    public func size(of face: Face) -> CGSize {
        face == .coverFront ? closedSize : CGSize(width: halfWidth, height: openSize.height)
    }

    /// 面の上の位置（ヒンジからの距離と、中央からの高さ）が、どこに見えるか。
    public func project(_ point: CGPoint, on face: Face) -> CGPoint {
        let plane = plane(of: face)
        let world = plane.origin + Double(point.x) * plane.across + Double(point.y) * plane.up
        let ratio = Double(distance) / (Double(distance) - world.z)
        return CGPoint(x: world.x * ratio, y: world.y * ratio)
    }

    /// 見えている位置にある面と、面の上の位置。手前の表紙を先に見る。
    public func hit(_ location: CGPoint) -> (face: Face, point: CGPoint)? {
        for face in [coverFace, .base] {
            let size = size(of: face)
            if let point = unproject(location, on: face), (0...size.width).contains(point.x), abs(point.y) <= size.height / 2 {
                return (face, point)
            }
        }
        return nil
    }

    /// 真横を向いた面は線にしか見えず、位置が決まらない。
    public func unproject(_ location: CGPoint, on face: Face) -> CGPoint? {
        let plane = plane(of: face)
        let (x, y, distance) = (Double(location.x), Double(location.y), Double(distance))
        func row(_ vector: SIMD3<Double>) -> SIMD2<Double> {
            SIMD2(distance * vector.x + x * vector.z, distance * vector.y + y * vector.z)
        }
        let matrix = simd_double2x2(columns: (row(plane.across), row(plane.up)))
        guard abs(matrix.determinant) > distance * distance * 0.001 else { return nil }
        let point = matrix.inverse * (SIMD2(x, y) * distance - row(plane.origin))
        return CGPoint(x: point.x, y: point.y)
    }

    private func plane(of face: Face) -> (origin: SIMD3<Double>, across: SIMD3<Double>, up: SIMD3<Double>) {
        let angle = Double(radians)
        let lift = face == .coverFront ? Double(thickness) : 0
        let origin = SIMD3(Double(hingeX) - lift * sin(angle), 0, lift * cos(angle) - Double(recess))
        let across = face == .base ? SIMD3(1, 0, 0) : SIMD3(cos(angle), 0, sin(angle))
        return (tilted(origin), tilted(across), tilted(SIMD3(0, 1, 0)))
    }

    private func tilted(_ vector: SIMD3<Double>) -> SIMD3<Double> {
        let (sine, cosine) = (sin(Double(tilt)), cos(Double(tilt)))
        return SIMD3(vector.x, vector.y * cosine - vector.z * sine, vector.y * sine + vector.z * cosine)
    }
}
