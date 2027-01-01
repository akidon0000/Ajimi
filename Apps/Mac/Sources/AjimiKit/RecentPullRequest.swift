import Foundation

/// 前に開いた PR。リンクの鍵は 1 回しか使えないので残さない。開き直すときは PR のページへ行く
public struct RecentPullRequest: Codable, Equatable, Identifiable, Sendable {
    public let server: URL
    public let pullRequest: Int
    public let title: String
    public let openedAt: Date
    public var id: String { "\(server.absoluteString)#\(pullRequest)" }

    public init(_ request: OpenRequest, openedAt: Date = .now) {
        server = request.server
        pullRequest = request.pullRequest
        title = request.title
        self.openedAt = openedAt
    }
}

public extension [RecentPullRequest] {
    /// 先頭に足す。同じ PR は 1 つにまとめ、古いものから捨てる
    func adding(_ recent: RecentPullRequest, limit: Int = 8) -> Self {
        Array(([recent] + filter { $0.id != recent.id }).prefix(limit))
    }
}
