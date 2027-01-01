import Foundation

/// PR のアプリの受け取り先
public enum BuildSource: Equatable, Sendable {
    /// ブラウザで見るためのサーバー（ADR 0032）
    case server(OpenRequest)
    /// GitHub Actions が GitHub に置いたもの（ADR 0038）
    case github(GitHubPullRequest)

    public var displayTitle: String {
        let (title, number) = switch self {
        case let .server(request): (request.title, request.pullRequest)
        case let .github(pullRequest): (pullRequest.title, pullRequest.number)
        }
        return title.isEmpty ? "PR #\(number)" : title
    }
}
