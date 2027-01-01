import Foundation

/// ビルド済みのアプリ（zip）を受け取る。サーバーからは 1 回限りの鍵で、GitHub からは利用者のログインで受け取る
public struct Downloader: Sendable {
    private let configuration: URLSessionConfiguration
    public init(configuration: URLSessionConfiguration = .ephemeral) { self.configuration = configuration }

    public func download(_ source: BuildSource, token: String? = nil, to file: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let urlRequest: URLRequest
        var followsRedirect = false
        switch source {
        case let .server(request):
            var serverRequest = URLRequest(url: request.server.appending(path: "api/mac/app"))
            serverRequest.setValue("Bearer \(request.token)", forHTTPHeaderField: "Authorization")
            urlRequest = serverRequest
        case let .github(pullRequest):
            guard let build = pullRequest.build else { throw AjimiError("この PR のビルドは、まだありません。") }
            // 公開のリポジトリでも、成果物の受け取りにはログインが要る
            guard token != nil else { throw AjimiError("受け取るには GitHub のログインが要ります。設定の「PR」でログインしてください。") }
            urlRequest = GitHub.request("repos/\(pullRequest.repository.name)/actions/artifacts/\(build.id)/zip", token: token)
            followsRedirect = true
        }
        let session = URLSession(configuration: configuration, delegate: DownloadDelegate(followsRedirect: followsRedirect, onProgress), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (temporary, response) = try await session.download(for: urlRequest)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if case let .github(pullRequest) = source, let error = GitHub.error(for: status, repository: pullRequest.repository, hasToken: true) { throw error }
        guard status == 200 else {
            if (300 ..< 400).contains(status) {
                throw AjimiError("サーバーのログインに止められました。サーバーの管理者に、/api/mac/app をログインなしで通す設定を頼んでください。")
            }
            struct Failure: Decodable { let error: String }
            let message = (try? Data(contentsOf: temporary)).flatMap { try? JSONDecoder().decode(Failure.self, from: $0).error }
            throw AjimiError(message ?? "アプリを受け取れませんでした（HTTP \(status)）。")
        }
        try FileManager.default.moveItem(at: temporary, to: file)
    }
}

private final class DownloadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    private let followsRedirect: Bool
    init(followsRedirect: Bool, _ onProgress: @escaping @Sendable (Double) -> Void) {
        self.followsRedirect = followsRedirect
        self.onProgress = onProgress
    }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [onProgress] progress, _ in onProgress(progress.fractionCompleted) }
    }

    /// サーバーの転送には従わない。鍵を別の場所へ送らず、ログイン画面をアプリと取り違えないため。
    /// GitHub は置き場所へ転送するので従うが、利用者のログインは渡さない
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard followsRedirect, let url = request.url, url.scheme == "https" else { return nil }
        return URLRequest(url: url)
    }
}
