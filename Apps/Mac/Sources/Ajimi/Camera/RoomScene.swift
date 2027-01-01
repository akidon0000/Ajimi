import AppKit
import SceneKit

/// 3D の部屋。Android エミュレーターの仮想シーンのように、中を歩き回って、壁の絵や QR を見せられる。
/// 床、壁、いくつかの箱、壁の絵（色の面と記号）。カメラは自動でゆっくり見回し、`move` と `turn` で動かせる。
@MainActor
final class RoomScene {
    let scene = SCNScene()
    private let cameraNode = SCNNode()
    private let renderer: SCNRenderer
    private var yaw: Float = 0
    private var position = SCNVector3(0, 1.5, 3)
    private var idleTurn = true

    init() {
        renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        build()
        let camera = SCNCamera()
        camera.fieldOfView = 70
        camera.zNear = 0.05
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        renderer.pointOfView = cameraNode
        apply()
    }

    /// 壁 1 枚（中心、向き、色）。
    private struct Wall {
        let center: SCNVector3
        let rotation: Float
        let color: NSColor
    }

    /// 壁の絵（記号、色、中心、向き）。
    private struct Poster {
        let letter: String
        let color: NSColor
        let center: SCNVector3
        let rotation: Float
    }

    /// 床に置く形（形、色、中心）。
    private struct Shape {
        let geometry: SCNGeometry
        let color: NSColor
        let center: SCNVector3
    }

    private func build() {
        scene.background.contents = NSColor(calibratedWhite: 0.18, alpha: 1)
        let floor = SCNFloor()
        floor.firstMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.55, alpha: 1)
        floor.reflectivity = 0.05
        scene.rootNode.addChildNode(SCNNode(geometry: floor))
        buildWalls()
        buildPosters()
        buildShapes()
        buildLights()
    }

    /// 壁（四方）。
    private func buildWalls() {
        let walls = [
            Wall(center: SCNVector3(0, 2, -6), rotation: 0, color: NSColor(srgbRed: 0.92, green: 0.88, blue: 0.80, alpha: 1)),
            Wall(center: SCNVector3(0, 2, 6), rotation: .pi, color: NSColor(srgbRed: 0.80, green: 0.88, blue: 0.92, alpha: 1)),
            Wall(center: SCNVector3(-6, 2, 0), rotation: .pi / 2, color: NSColor(srgbRed: 0.88, green: 0.92, blue: 0.80, alpha: 1)),
            Wall(center: SCNVector3(6, 2, 0), rotation: -.pi / 2, color: NSColor(srgbRed: 0.92, green: 0.82, blue: 0.86, alpha: 1))
        ]
        for wall in walls {
            let plane = SCNPlane(width: 12, height: 4)
            plane.firstMaterial?.diffuse.contents = wall.color
            plane.firstMaterial?.isDoubleSided = true
            let node = SCNNode(geometry: plane)
            node.position = wall.center
            node.eulerAngles.y = CGFloat(wall.rotation)
            scene.rootNode.addChildNode(node)
        }
    }

    /// 壁の絵（色の面に記号）。
    private func buildPosters() {
        let posters = [
            Poster(letter: "A", color: .systemBlue, center: SCNVector3(-2, 2, -5.95), rotation: 0),
            Poster(letter: "B", color: .systemOrange, center: SCNVector3(2, 2, -5.95), rotation: 0),
            Poster(letter: "C", color: .systemGreen, center: SCNVector3(0, 2, 5.95), rotation: .pi),
            Poster(letter: "D", color: .systemPurple, center: SCNVector3(-5.95, 2, 0), rotation: .pi / 2),
            Poster(letter: "E", color: .systemRed, center: SCNVector3(5.95, 2, 0), rotation: -.pi / 2)
        ]
        for poster in posters {
            let plane = SCNPlane(width: 2, height: 2)
            plane.firstMaterial?.diffuse.contents = Self.posterImage(letter: poster.letter, color: poster.color)
            let node = SCNNode(geometry: plane)
            node.position = poster.center
            node.eulerAngles.y = CGFloat(poster.rotation)
            scene.rootNode.addChildNode(node)
        }
    }

    /// 箱と球。
    private func buildShapes() {
        let shapes = [
            Shape(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0.05), color: .systemTeal, center: SCNVector3(-1.5, 0.5, -2)),
            Shape(geometry: SCNBox(width: 0.8, height: 1.6, length: 0.8, chamferRadius: 0.05), color: .systemYellow, center: SCNVector3(1.8, 0.8, -3)),
            Shape(geometry: SCNSphere(radius: 0.6), color: .systemPink, center: SCNVector3(0, 0.6, -4)),
            Shape(geometry: SCNCylinder(radius: 0.5, height: 1.2), color: .systemIndigo, center: SCNVector3(3, 0.6, 1))
        ]
        for shape in shapes {
            shape.geometry.firstMaterial?.diffuse.contents = shape.color
            let node = SCNNode(geometry: shape.geometry)
            node.position = shape.center
            scene.rootNode.addChildNode(node)
        }
    }

    /// 灯り。
    private func buildLights() {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 250
        scene.rootNode.addChildNode(ambient)
        let spot = SCNNode()
        spot.light = SCNLight()
        spot.light?.type = .omni
        spot.light?.intensity = 450
        spot.position = SCNVector3(0, 3.5, 0)
        scene.rootNode.addChildNode(spot)
    }

    private static func posterImage(letter: String, color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 256, height: 256))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 256, height: 256).fill()
        NSColor.white.setStroke()
        let frame = NSBezierPath(rect: NSRect(x: 8, y: 8, width: 240, height: 240))
        frame.lineWidth = 8
        frame.stroke()
        (letter as NSString).draw(at: NSPoint(x: 86, y: 40), withAttributes: [
            .font: NSFont.systemFont(ofSize: 170, weight: .heavy),
            .foregroundColor: NSColor.white
        ])
        image.unlockFocus()
        return image
    }

    /// 向いている方向へ進む（前は正）、横へ動く（右は正）。
    func move(forward: Float, right: Float) {
        let sine = sin(yaw), cosine = cos(yaw)
        position.x += CGFloat(-sine * forward + cosine * right)
        position.z += CGFloat(-cosine * forward - sine * right)
        position.x = min(max(position.x, -5.5), 5.5)
        position.z = min(max(position.z, -5.5), 5.5)
        apply()
    }

    /// 向きを変える（右へ回るのが正、ラジアン）。
    func turn(by radians: Float) {
        idleTurn = false
        yaw -= radians
        apply()
    }

    func resumeIdleTurn() {
        idleTurn = true
    }

    private func apply() {
        cameraNode.position = position
        cameraNode.eulerAngles = SCNVector3(0, CGFloat(yaw), 0)
    }

    /// 1 枚描く。何も操作されていない間は、ゆっくり見回す。
    func render(at time: TimeInterval) -> CIImage? {
        if idleTurn {
            yaw += 0.004
            apply()
        }
        let image = renderer.snapshot(atTime: time, with: CGSize(width: 720, height: 1280), antialiasingMode: .multisampling4X)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
