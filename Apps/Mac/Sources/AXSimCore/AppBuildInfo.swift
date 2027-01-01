import Foundation

/// 端末に入っているアプリの、版とビルド。画面のそばに出し、どのアプリを見ているかを分かるようにする。
public struct AppBuildInfo: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var version: String?
    public var build: String?
    public var minimumOS: String?
    /// アプリのフォルダ。入れ直すたびに変わるので、同じものかどうかの目印にする。
    public var bundlePath: String
    /// 実行ファイルを作った時刻。
    public var builtAt: Date?
    /// アプリが自分の Info.plist に書いている、ブランチとコミット（`GitBranch`、`GitCommit`）。書いていないアプリのほうが多い。
    public var branch: String?
    public var commit: String?

    /// 「1.2 (34)」。
    public var versionText: String? {
        switch (version, build) {
        case let (version?, build?): "\(version) (\(build))"
        case let (version?, nil): version
        case let (nil, build?): "(\(build))"
        case (nil, nil): nil
        }
    }

    /// 利用者が入れたアプリだけを読む。ホーム画面や標準のアプリは nil。
    public static func read(udid: String, bundleID: String, devicesRoot: URL = InstalledAppsOnDisk.defaultDevicesRoot) -> AppBuildInfo? {
        guard let (bundle, info) = InstalledAppsOnDisk.bundles(udid: udid, devicesRoot: devicesRoot)
            .first(where: { $0.info["CFBundleIdentifier"] as? String == bundleID }) else { return nil }
        func text(_ key: String) -> String? {
            (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        let executable = text("CFBundleExecutable").map { bundle.appendingPathComponent($0).path }
        return AppBuildInfo(
            bundleID: bundleID,
            name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? bundleID,
            version: text("CFBundleShortVersionString"), build: text("CFBundleVersion"), minimumOS: text("MinimumOSVersion"),
            bundlePath: bundle.path,
            builtAt: executable.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date },
            branch: text("GitBranch"), commit: text("GitCommit")
        )
    }
}
