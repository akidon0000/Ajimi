import Foundation
import Testing
@testable import AjimiKit

/// 受け取りで転送されたとき。利用者の GitHub のトークンと、サーバーの鍵を、ほかの場所へ送らない
@Suite(.serialized) struct DownloaderTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "ajimi-download-\(UUID().uuidString)")

    private func downloader() -> Downloader {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectProtocol.self]
        RedirectProtocol.seen.removeAll()
        return Downloader(configuration: configuration)
    }

    @Test func GitHubの転送先には_トークンを渡さない() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let pullRequest = GitHubPullRequest(repository: Repository("me/app")!, number: 1, title: "", commit: "s", branch: "b", isFork: false, build: .init(id: 5, commit: "s"))
        try await downloader().download(.github(pullRequest), token: "ghp_secret", to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "中身")
        #expect(RedirectProtocol.seen.map(\.host) == ["api.github.com", "storage.example.com"])
        #expect(RedirectProtocol.seen.map(\.authorization) == ["Bearer ghp_secret", nil])
    }

    @Test func サーバーの転送には従わない() async throws {
        let request = try OpenRequest(url: URL(string: "ajimi://open?server=https://ios.example.com&token=\(String(repeating: "k", count: 30))&pr=1")!)
        await #expect(throws: AjimiError.self) { try await downloader().download(.server(request), to: file) }
        #expect(RedirectProtocol.seen.map(\.host) == ["ios.example.com"])
        #expect(!FileManager.default.fileExists(atPath: file.path), "ログイン画面などを、アプリとして残さない")
    }
}

/// storage.example.com 以外は、そこへ転送する
private final class RedirectProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var seen: [(host: String, authorization: String?)] = []

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        Self.seen.append((url.host()!, request.value(forHTTPHeaderField: "Authorization")))
        guard url.host() != "storage.example.com" else {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("中身".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var next = request
        next.url = URL(string: "https://storage.example.com/app.zip")
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": next.url!.absoluteString])!
        client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
