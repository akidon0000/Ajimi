import Foundation

/// Core が返す文言の言語。アプリは String Catalog を使うが、Core は MCP サーバーからも使うため、
/// リソースバンドルに頼らず表で持つ（バンドルが見つからないとクラッシュする Bundle.module を避ける）。
public enum OutputLanguage: String, Sendable, Codable, CaseIterable {
    case japanese = "ja"
    case english = "en"

    /// macOS の優先言語から決める。
    public static var preferred: OutputLanguage {
        let first = Locale.preferredLanguages.first ?? "en"
        return first.hasPrefix("ja") ? .japanese : .english
    }

    /// 読み上げの区切り。日本語の VoiceOver は読点で区切る。
    var separator: String {
        switch self {
        case .japanese: "、"
        case .english: ", "
        }
    }

    func pick(_ japanese: String, _ english: String) -> String {
        switch self {
        case .japanese: japanese
        case .english: english
        }
    }
}
