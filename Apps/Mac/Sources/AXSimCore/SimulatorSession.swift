import AXSimBridge
import CoreGraphics
import Foundation

/// 1 台のシミュレーターのアクセシビリティを読む・操作する。
/// 呼び出しは iOS 側との往復で止まるので、メインスレッドから呼ばない。
public final class SimulatorSession: @unchecked Sendable {
    public let device: SimulatorDevice
    let bridgeDevice: AXSBDevice
    private let lock = NSLock()
    private var client: AXSBAccessibilityClient
    private var sideways: SidewaysScreen?
    /// 直前のツリーの座標が、横倒しのままだったか。
    private var isTreeSideways = false

    /// 映している画面が横倒しのとき、ツリーと座標を正しい向きに直す。
    public var sidewaysScreen: SidewaysScreen? {
        get { lock.withLock { sideways } }
        set { lock.withLock { sideways = newValue } }
    }

    var accessibility: AXSBAccessibilityClient {
        lock.withLock { client }
    }

    public init(udid: String, service: SimulatorService) throws {
        bridgeDevice = try service.bridgeDevice(udid: udid)
        device = SimulatorService.makeDevice(bridgeDevice)
        client = AXSBAccessibilityClient(device: bridgeDevice)
    }

    /// 最前面のアプリのツリーを取る。
    /// 中身の無いアプリ要素しか返らないときも、取れなかったとして `noFrontmostApplication` を投げる。
    public func snapshot(maxDepth: Int = 60) throws -> AXSnapshot {
        let dictionary: [String: Any]
        do {
            dictionary = try accessibility.snapshot(withMaxDepth: maxDepth)
        } catch let error as AXSBError where error.code == .noFrontmostApplication {
            throw SimulatorError.noFrontmostApplication
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
        let root = AXNodeDecoder.decode(dictionary)
        let snapshot = AXSnapshot(root: root, assistiveFocusID: dictionary["focusedElementID"] as? String)
        guard !snapshot.isHollow else {
            throw SimulatorError.noFrontmostApplication
        }
        guard let sidewaysScreen else { return snapshot }
        lock.withLock { isTreeSideways = !sidewaysScreen.isUpright(root: root) }
        return AXSnapshot(root: sidewaysScreen.upright(root: root), capturedAt: snapshot.capturedAt, assistiveFocusID: snapshot.assistiveFocusID)
    }

    /// アクセシビリティの問い合わせ口を作り直す（別のトークンで AXPTranslator に問い合わせる）。
    /// 覚えていた要素は捨てるので、操作の前にツリーを取り直す。
    public func renewAccessibilityClient() {
        let renewed = AXSBAccessibilityClient(device: bridgeDevice)
        lock.withLock { client = renewed }
    }

    /// ツリーを取る。最前面のアプリが取れなければ、シミュレーターの中のブリッジを起動し直し、
    /// 問い合わせ口も作り直して 1 回だけやり直す。
    ///
    /// シミュレーターの起動の途中にツリーを求めると、その起動の間ずっとブリッジが応えなくなる（Xcode 27.1 で確認）。
    /// `com.apple.CoreSimulator.bridge` を起動し直すと戻る。
    public func snapshotRecovering(maxDepth: Int = 60, simctl: Simctl = Simctl()) async throws -> AXSnapshot {
        do {
            return try snapshot(maxDepth: maxDepth)
        } catch SimulatorError.noFrontmostApplication {
            try await simctl.restartAccessibilityBridge(udid: device.udid)
            renewAccessibilityClient()
            try await Task.sleep(for: .seconds(2))
            return try snapshot(maxDepth: maxDepth)
        }
    }

    /// 座標（ポイント）にある要素。
    public func element(at point: CGPoint) throws -> AXNode {
        do {
            let sideways = lock.withLock { isTreeSideways ? self.sideways : nil }
            let node = try AXNodeDecoder.decode(accessibility.element(at: sideways?.native(point) ?? point))
            return sideways?.upright(node) ?? node
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }

    /// 各ストップの中心をヒットテストする。監査の「タッチで選択できない」に使う。
    public func hitTest(stops: [AXNode]) -> [String: String] {
        var result = [String: String]()
        for node in stops.prefix(300) {
            if let hit = try? element(at: node.center) {
                result[node.id] = hit.id
            }
        }
        return result
    }

    public func perform(_ action: ElementAction, on elementID: String) throws {
        do {
            try accessibility.performAction(action.rawValue, onElement: elementID)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }

    public func setValue(_ value: String, on elementID: String) throws {
        do {
            try accessibility.setValue(value, onElement: elementID)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }

    /// 座標にある要素を実行する（VoiceOver のダブルタップと同じ）。当たった要素を返す。
    @discardableResult
    public func activate(at point: CGPoint) throws -> AXNode {
        let node = try element(at: point)
        try perform(.press, on: node.id)
        return node
    }

    /// 今の画面の画像（端末の画素単位）。
    /// `pointSize` を渡すと、画面が複数ある端末でツリーと形の合う画面を撮る。
    public func screenshot(pointSize: CGSize = .zero) throws -> CGImage {
        let framebuffer: AXSBFramebuffer
        do {
            framebuffer = try AXSBFramebuffer(device: bridgeDevice, pointSize: pointSize)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
        guard let image = framebuffer.copyImage() else {
            throw SimulatorError.bridge("画面を取得できません。")
        }
        return image
    }

    /// 画面の更新を追う。アプリの表示に使う。
    public func makeFramebuffer(pointSize: CGSize = .zero) throws -> AXSBFramebuffer {
        do {
            return try AXSBFramebuffer(device: bridgeDevice, pointSize: pointSize)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }
}

/// 要素に送れるアクション。VoiceOver の操作に対応させている。
public enum ElementAction: String, Sendable, Codable, CaseIterable {
    /// ダブルタップ
    case press = "AXPress"
    /// 2 本指でこする（戻る・閉じる）
    case escape = "AXCancel"
    /// 上下スワイプ（調整可能な要素）
    case increment = "AXIncrement"
    case decrement = "AXDecrement"
    /// 3 本指スワイプ
    case scrollDown = "AXScrollDownByPage"
    case scrollUp = "AXScrollUpByPage"
    case scrollLeft = "AXScrollLeftByPage"
    case scrollRight = "AXScrollRightByPage"
    case scrollToVisible = "AXScrollToVisible"
    case showMenu = "AXShowMenu"
}
