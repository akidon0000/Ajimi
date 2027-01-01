import Foundation

/// GitHub のリポジトリ。`owner/name` でも、リポジトリや PR の URL でも指定できる
public struct Repository: Hashable, Sendable, Identifiable {
    public let name: String
    public var id: String { name.lowercased() }
    public var url: URL { URL(string: "https://github.com/\(name)")! }

    public init?(_ text: String) {
        var path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = path.range(of: #"^(https?://)?(www\.)?github\.com/"#, options: [.regularExpression, .caseInsensitive]) { path.removeSubrange(range) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let owner = String(parts[0])
        let name = String(parts[1].prefix { $0 != "?" && $0 != "#" })
        let repository = name.hasSuffix(".git") ? String(name.dropLast(4)) : name
        guard owner.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9-]*/) != nil, repository.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil,
              repository != ".", repository != ".." else { return nil }
        self.name = "\(owner)/\(repository)"
    }
}

/// GitHub で開いている PR と、GitHub Actions が置いたアプリ（ADR 0038）
public struct GitHubPullRequest: Hashable, Sendable, Identifiable {
    public struct Build: Hashable, Sendable {
        public let id: Int
        public let commit: String
    }

    public let repository: Repository
    public let number: Int
    public let title: String
    public let commit: String
    public let branch: String
    /// ほかの人のリポジトリ（フォーク）からの PR
    public let isFork: Bool
    public let build: Build?

    public var id: String { "\(repository.id)#\(number)" }
    public var url: URL { repository.url.appending(path: "pull/\(number)") }
    /// 最後のコミットのビルドが、もうできているか
    public var isBuildLatest: Bool { build?.commit == commit }
}

public struct GitHub: Sendable {
    /// GitHub Actions が置く成果物の名前（Tools/ajimi-workflow.yml）
    static let artifactName = "ajimi-app"
    private let token: String?
    private let session: URLSession

    public init(token: String?, configuration: URLSessionConfiguration = .ephemeral) {
        self.token = token
        session = URLSession(configuration: configuration)
    }

    public func pullRequests(in repository: Repository) async throws -> [GitHubPullRequest] {
        async let pulls = get("repos/\(repository.name)/pulls?state=open&sort=updated&direction=desc&per_page=50", repository)
        async let artifacts = get("repos/\(repository.name)/actions/artifacts?name=\(Self.artifactName)&per_page=100", repository)
        return try await Self.combine(pulls: pulls, artifacts: artifacts, in: repository)
    }

    static func request(_ path: String, token: String?) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func get(_ path: String, _ repository: Repository) async throws -> Data {
        let (data, response) = try await session.data(for: Self.request(path, token: token))
        if let error = Self.error(for: (response as? HTTPURLResponse)?.statusCode ?? 0, repository: repository, hasToken: token != nil) { throw error }
        return data
    }

    static func error(for status: Int, repository: Repository, hasToken: Bool) -> AjimiError? {
        switch status {
        case 200: nil
        case 401: AjimiError("GitHub のログインが切れています。設定の「PR」で、ログインし直してください。")
        case 404 where hasToken: AjimiError("\(repository.name) が見つからないか、読む権限がありません。")
        case 404: AjimiError("\(repository.name) が見つかりません。非公開なら、設定の「PR」で GitHub にログインしてください。")
        case 403, 429: AjimiError("GitHub に断られました。回数の上限に達したか、権限が足りません。しばらく待つか、設定の「PR」を確かめてください。")
        case 410: AjimiError("このビルドは期限が切れて消えています。GitHub でビルドし直してください。")
        default: AjimiError("GitHub から受け取れませんでした（HTTP \(status)）。")
        }
    }

    /// PR とビルドを、リポジトリとブランチの組で結び付ける。
    /// ブランチの名前だけで結ぶと、フォークの同じ名前のブランチのアプリを、自分の PR のものと取り違える
    static func combine(pulls: Data, artifacts: Data, in repository: Repository) throws -> [GitHubPullRequest] {
        struct Pull: Decodable {
            struct Head: Decodable {
                struct Repo: Decodable { let id: Int }
                let ref: String, sha: String, repo: Repo?
            }
            struct Base: Decodable { let repo: Head.Repo }
            let number: Int, title: String, head: Head, base: Base
        }
        struct Artifacts: Decodable {
            struct Artifact: Decodable {
                struct Run: Decodable { let head_repository_id: Int?, head_branch: String?, head_sha: String? }
                let id: Int, name: String, expired: Bool, created_at: String, workflow_run: Run?
            }
            let artifacts: [Artifact]
        }
        let builds = try JSONDecoder().decode(Artifacts.self, from: artifacts).artifacts
            .filter { !$0.expired && $0.name == artifactName }
            .sorted { $0.created_at > $1.created_at }
        return try JSONDecoder().decode([Pull].self, from: pulls).map { pull in
            let matches = builds.filter { $0.workflow_run?.head_repository_id == pull.head.repo?.id && pull.head.repo != nil && $0.workflow_run?.head_branch == pull.head.ref }
            // 最後のコミットのものが無ければ、ひとつ前までのビルドを使う
            let build = matches.first { $0.workflow_run?.head_sha == pull.head.sha } ?? matches.first
            return GitHubPullRequest(
                repository: repository, number: pull.number, title: pull.title, commit: pull.head.sha, branch: pull.head.ref,
                isFork: pull.head.repo?.id != pull.base.repo.id,
                build: build.flatMap { found in found.workflow_run?.head_sha.map { .init(id: found.id, commit: $0) } }
            )
        }
    }
}
