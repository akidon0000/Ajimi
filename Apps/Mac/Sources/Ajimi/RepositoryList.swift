import AjimiKit
import Foundation
import Observation

/// 登録したリポジトリと、そこで開いている PR。マージされたり閉じられたりした PR は、次に読んだときに消える
@MainActor @Observable
final class RepositoryList {
    private(set) var repositories: [Repository]
    private(set) var pullRequests: [Repository.ID: [GitHubPullRequest]] = [:]
    private(set) var errors: [Repository.ID: String] = [:]
    private(set) var isLoading = false
    let account: GitHubAccount

    private static let key = "repositories"
    @ObservationIgnored private var watching: Task<Void, Never>?

    init(account: GitHubAccount) {
        self.account = account
        repositories = (UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(Repository.init)
    }

    func add(_ repository: Repository) {
        guard !repositories.contains(where: { $0.id == repository.id }) else { return }
        repositories.append(repository)
        save()
        Task { await refresh() }
    }

    func remove(_ repository: Repository) {
        repositories.removeAll { $0.id == repository.id }
        pullRequests[repository.id] = nil
        errors[repository.id] = nil
        save()
    }

    private func save() { UserDefaults.standard.set(repositories.map(\.name), forKey: Self.key) }

    /// 窓が複数あっても、読みに行くのは 1 つだけにする
    func watch() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                // ログインしていないと、1 時間に 60 回までしか読めない
                try? await Task.sleep(for: .seconds(self.account.login == .none ? 600 : 60))
            }
        }
    }

    func refresh() async {
        guard !isLoading, !repositories.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        let github = GitHub(token: await account.token())
        for repository in repositories {
            do {
                let found = try await github.pullRequests(in: repository)
                // 読んでいる間に外されたものは戻さない
                guard repositories.contains(repository) else { continue }
                pullRequests[repository.id] = found
                errors[repository.id] = nil
            } catch {
                errors[repository.id] = error.localizedDescription
                account.forget()
            }
        }
    }
}
