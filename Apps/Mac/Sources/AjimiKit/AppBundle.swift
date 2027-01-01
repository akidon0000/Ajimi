import Foundation

public struct AppBundle: Equatable, Sendable {
    public let url: URL
    public let identifier: String
    public let minimumOS: String

    init(url: URL, identifier: String, minimumOS: String) {
        self.url = url
        self.identifier = identifier
        self.minimumOS = minimumOS
    }

    /// zip を解凍した場所から、1 つだけ入っている .app を読む
    public init(in folder: URL) throws {
        let apps = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first,
              let info = NSDictionary(contentsOf: app.appending(path: "Info.plist")),
              let identifier = info["CFBundleIdentifier"] as? String,
              // simctl の引数になるので、オプションに見える文字列を通さない
              identifier.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.-]*/) != nil
        else { throw AjimiError("受け取ったファイルから、アプリを読み取れませんでした。") }
        guard (info["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneSimulator") == true else {
            throw AjimiError("このアプリは、Simulator 向けにビルドされていません。")
        }
        url = app
        self.identifier = identifier
        minimumOS = info["MinimumOSVersion"] as? String ?? "0"
    }
}
