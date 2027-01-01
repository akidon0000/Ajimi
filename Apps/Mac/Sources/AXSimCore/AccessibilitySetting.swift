import Foundation

/// シミュレーターの「設定 > アクセシビリティ」の入・切。iOS の libAccessibility の関数で切り替える（ax-simulator の ADR 0014）。
/// どれも切り替えた瞬間に動いているアプリへ反映される。
public enum AccessibilitySetting: String, Sendable, CaseIterable, Codable {
    case voiceOver = "voiceover"
    case boldText = "bold_text"
    case buttonShapes = "button_shapes"
    case onOffLabels = "on_off_labels"
    case increaseContrast = "increase_contrast"
    case reduceTransparency = "reduce_transparency"
    case reduceMotion = "reduce_motion"
    case smartInvert = "smart_invert"
    case classicInvert = "classic_invert"
    case grayscale
    case differentiateWithoutColor = "differentiate_without_color"
    case reduceWhitePoint = "reduce_white_point"

    /// 今の値を返す関数の名前。
    var getter: String {
        switch self {
        case .voiceOver: "_AXSVoiceOverTouchEnabled"
        case .boldText: "_AXSEnhanceTextLegibilityEnabled"
        case .buttonShapes: "_AXSButtonShapesEnabled"
        case .onOffLabels: "_AXSIncreaseButtonLegibility"
        case .increaseContrast: "_AXDarkenSystemColors"
        case .reduceTransparency: "_AXSEnhanceBackgroundContrastEnabled"
        case .reduceMotion: "_AXSReduceMotionEnabled"
        case .smartInvert: "_AXSInvertColorsEnabled"
        case .classicInvert: "_AXSClassicInvertColorsEnabled"
        case .grayscale: "_AXSGrayscaleEnabled"
        case .differentiateWithoutColor: "_AXSDifferentiateWithoutColorEnabled"
        case .reduceWhitePoint: "_AXSReduceWhitePointEnabled"
        }
    }

    /// 値を変える関数の名前。
    var setter: String {
        switch self {
        case .voiceOver: "_AXSVoiceOverTouchSetEnabled"
        case .boldText: "_AXSSetEnhanceTextLegibilityEnabled"
        case .buttonShapes: "_AXSSetButtonShapesEnabled"
        case .onOffLabels: "_AXSSetIncreaseButtonLegibility"
        case .increaseContrast: "_AXSSetDarkenSystemColors"
        case .reduceTransparency: "_AXSSetEnhanceBackgroundContrastEnabled"
        case .reduceMotion: "_AXSSetReduceMotionEnabled"
        case .smartInvert: "_AXSInvertColorsSetEnabled"
        case .classicInvert: "_AXSClassicInvertColorsSetEnabled"
        case .grayscale: "_AXSGrayscaleSetEnabled"
        case .differentiateWithoutColor: "_AXSSetDifferentiateWithoutColorEnabled"
        case .reduceWhitePoint: "_AXSSetReduceWhitePointEnabled"
        }
    }

    /// 同時に入れられない組（反転は、スマートとクラシックのどちらか一方）。
    public var exclusive: AccessibilitySetting? {
        switch self {
        case .smartInvert: .classicInvert
        case .classicInvert: .smartInvert
        default: nil
        }
    }

    /// ヘルパーの出力（`名前=0|1` の行）を読む。
    static func parse(_ output: String) -> [AccessibilitySetting: Bool] {
        var result = [AccessibilitySetting: Bool]()
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let setting = allCases.first(where: { $0.getter == parts[0] }) else { continue }
            result[setting] = parts[1] == "1"
        }
        return result
    }
}

public extension Simctl {
    // MARK: - アクセシビリティの設定

    /// すべての設定の今の値。
    func accessibilitySettings(udid: String) async throws -> [AccessibilitySetting: Bool] {
        let tool = try await SimulatorHelpers.settingsTool()
        let output = try await spawn(udid: udid, executable: tool.path, arguments: ["get"] + AccessibilitySetting.allCases.map(\.getter))
        return AccessibilitySetting.parse(String(data: output, encoding: .utf8) ?? "")
    }

    /// 設定を変えて、変えたあとの値を返す。反転のように同時に入れられないものは、もう一方を切る。
    @discardableResult
    func setAccessibility(_ setting: AccessibilitySetting, enabled: Bool, udid: String) async throws -> Bool {
        let tool = try await SimulatorHelpers.settingsTool()
        if enabled, let other = setting.exclusive {
            _ = try await spawn(udid: udid, executable: tool.path, arguments: ["set", other.getter, other.setter, "0"])
        }
        let output = try await spawn(udid: udid, executable: tool.path, arguments: ["set", setting.getter, setting.setter, enabled ? "1" : "0"])
        return AccessibilitySetting.parse(String(data: output, encoding: .utf8) ?? "")[setting] ?? enabled
    }

    /// 外観がダークか。
    func isDarkAppearance(udid: String) async throws -> Bool {
        let data = try await run(["ui", udid, "appearance"])
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "dark"
    }
}
