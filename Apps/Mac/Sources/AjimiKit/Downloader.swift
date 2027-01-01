import Foundation

/// 1 回限りの鍵と引き換えに、ビルド済みのアプリ（zip）を受け取る
public struct Downloader: Sendable {
    private let configuration: URLSessionConfiguration
    public init(configuration: URLSessionConfiguration = .ephemeral) { self.configuration = configuration }

    public func download(_ request: OpenRequest, to file: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        var urlRequest = URLRequest(url: request.server.appending(path: "api/mac/app"))
        urlRequest.setValue("Bearer \(request.token)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: configuration, delegate: DownloadDelegate(onProgress), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (temporary, response) = try await session.download(for: urlRequest)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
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
    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [onProgress] progress, _ in onProgress(progress.fractionCompleted) }
    }

    /// 鍵を別の場所へ送らず、ログイン画面をアプリと取り違えないように、転送には従わない
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest) async -> URLRequest? { nil }
}
