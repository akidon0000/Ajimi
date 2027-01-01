import AjimiKit
import Foundation
import Observation
import Security

/// GitHub のログイン。利用者が入れたトークンか、この Mac の gh コマンドのログインを使う
@MainActor @Observable
final class GitHubAccount {
    enum Login { case token, gh, none }

    private(set) var login = Login.none
    @ObservationIgnored private var cached: String?

    /// `token` を渡すと、キーチェーンも gh も見ない（テスト用）
    init(token: String? = nil) {
        cached = token
        if token != nil { login = .token }
    }

    func token() async -> String? {
        if let cached { return cached }
        if let saved = Keychain.read() {
            (cached, login) = (saved, .token)
        } else if let found = await Self.ghToken() {
            (cached, login) = (found, .gh)
        } else {
            login = .none
        }
        return cached
    }

    /// 空なら、入れたトークンを消す
    func save(_ token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty { Keychain.delete() } else { Keychain.save(token) }
        cached = nil
        _ = await self.token()
    }

    /// 断られたときは、次に取り直す
    func forget() { cached = nil }

    /// Finder から開いたアプリには PATH が無いので、よくある場所を順に見る
    private static func ghToken() async -> String? {
        let home = NSHomeDirectory()
        for path in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "\(home)/.local/share/mise/shims/gh", "\(home)/.local/bin/gh"]
            where FileManager.default.isExecutableFile(atPath: path) {
            guard let data = try? await Command().run(path, ["auth", "token", "--hostname", "github.com"]) else { continue }
            let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty { return token }
        }
        return nil
    }
}

private enum Keychain {
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "dev.akidon0000.ajimi.github", kSecAttrAccount: "token"]
    }

    static func read() -> String? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String) {
        delete()
        SecItemAdd(item.merging([kSecValueData: Data(token.utf8)]) { $1 } as CFDictionary, nil)
    }

    static func delete() { SecItemDelete(item as CFDictionary) }
}
