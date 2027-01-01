import AXSimBridge
import Foundation

/// CoreSimulator への入口。プロセスで 1 個を共有する。
public final class SimulatorService: @unchecked Sendable {
    public static let shared = Result { try SimulatorService() }

    let bridge: AXSBSimulatorService

    init() throws {
        let developerDir = try DeveloperDirectory.resolve()
        do {
            bridge = try AXSBSimulatorService(developerDir: developerDir)
        } catch {
            throw SimulatorError.bridge(error.localizedDescription)
        }
    }

    /// 起動中を先に、新しい OS を先に並べる。
    public func devices() -> [SimulatorDevice] {
        bridge.devices().map(Self.makeDevice).filter(\.isAvailable).sorted { lhs, rhs in
            if lhs.isBooted != rhs.isBooted {
                return lhs.isBooted
            }
            if lhs.runtimeName != rhs.runtimeName {
                return lhs.runtimeName.compare(rhs.runtimeName, options: .numeric) == .orderedDescending
            }
            return lhs.name.compare(rhs.name, options: .numeric) == .orderedAscending
        }
    }

    public func device(udid: String) -> SimulatorDevice? {
        bridge.device(withUDID: udid).map(Self.makeDevice)
    }

    func bridgeDevice(udid: String) throws -> AXSBDevice {
        guard let device = bridge.device(withUDID: udid) else { throw SimulatorError.deviceNotFound(udid) }
        return device
    }

    static func makeDevice(_ device: AXSBDevice) -> SimulatorDevice {
        SimulatorDevice(
            udid: device.udid,
            name: device.name,
            state: device.stateString,
            runtimeName: device.runtimeName,
            runtimeIdentifier: device.runtimeIdentifier,
            deviceTypeName: device.deviceTypeName,
            dataPath: device.dataPath,
            isBooted: device.isBooted,
            isAvailable: device.isAvailable,
            lastBootedAt: device.lastBootedAt
        )
    }
}
