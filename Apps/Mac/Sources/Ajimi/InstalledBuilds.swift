import AjimiKit
import AXSimCore
import Foundation
import Observation

/// 端末に入れたアプリが、どの PR のものか
struct BuildOrigin: Codable, Equatable {
    var pullRequest: Int
    var title: String
    var branch: String?
    var commit: String?
    /// PR のページ
    var url: URL
    /// 入れたときのアプリのフォルダ。入れ直すと変わる
    var bundlePath: String

    init(_ source: BuildSource, bundlePath: String) {
        self.bundlePath = bundlePath
        switch source {
        case let .github(pull):
            (pullRequest, title, branch, url) = (pull.number, pull.title, pull.branch, pull.url)
            // 最後のコミットのビルドがまだ無いときは、前のものを入れている
            commit = pull.build?.commit
        case let .server(link):
            (pullRequest, title, branch, commit) = (link.pullRequest, link.title, link.branch, link.commit)
            url = link.server.appending(path: "pr/\(link.pullRequest)")
        }
    }
}

/// Ajimi が入れたアプリの記録。次に起動したときも分かるように残す
@MainActor @Observable
final class InstalledBuilds {
    private var origins: [String: BuildOrigin] { didSet { defaults.set(try? JSONEncoder().encode(origins), forKey: Self.key) } }
    private let defaults: UserDefaults
    private static let key = "installedBuilds"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        origins = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: BuildOrigin].self, from: $0) } ?? [:]
    }

    func record(_ origin: BuildOrigin, bundleID: String, on udid: String) { origins["\(udid)/\(bundleID)"] = origin }

    /// そのアプリを入れた PR。Xcode などで入れ直されていたら、別のものなので nil
    func origin(of app: AppBuildInfo, on udid: String) -> BuildOrigin? {
        origins["\(udid)/\(app.bundleID)"].flatMap { $0.bundlePath == app.bundlePath ? $0 : nil }
    }
}
