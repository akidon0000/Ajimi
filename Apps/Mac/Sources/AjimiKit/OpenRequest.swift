import Foundation

/// 利用者に見せるエラー
public struct AjimiError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Web のページが開く `ajimi://open?server=…&token=…&pr=…&title=…&branch=…&commit=…`（ADR 0032）。
/// どの Web ページからも送れるので、中身は信用しない。
public struct OpenRequest: Equatable, Sendable {
    public let server: URL
    public let token: String
    public let pullRequest: Int
    public let title: String
    /// どのブランチの、どのコミットか。古いサーバーは送らない
    public let branch: String?
    public let commit: String?

    public init(url: URL) throws {
        let invalid = AjimiError("このリンクは開けません。PR のページから開き直してください。")
        guard url.scheme?.lowercased() == "ajimi", url.host() == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { throw invalid }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard let server = value("server").flatMap(URL.init(string:)).flatMap(Self.origin),
              let token = value("token"), token.wholeMatch(of: /[A-Za-z0-9_-]{20,200}/) != nil,
              let pullRequest = value("pr").flatMap(Int.init), pullRequest > 0
        else { throw invalid }
        self.server = server
        self.token = token
        self.pullRequest = pullRequest
        title = String((value("title") ?? "").prefix(200))
        branch = value("branch").map { String($0.prefix(200)) }
        commit = value("commit").flatMap { $0.wholeMatch(of: /[0-9a-f]{7,40}/) == nil ? nil : $0 }
    }

    /// 通信の途中で差し替えられないよう https に限る。手元で試すときの localhost だけは http でよい
    private static func origin(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased(), !host.isEmpty,
              url.user() == nil, url.password() == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(host))
        else { return nil }
        return URL(string: "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")")
    }
}
