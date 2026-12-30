import Foundation
import Observation
import Security

/// 見本のログイン。通信はしない。ログインした名前は、実際のアプリと同じように Keychain に残す
/// （端末を返すと、ここも消えることを見せるため）。
@Observable
final class Account {
    static let sampleName = "Guest"
    static let samplePassword = "demo1234"

    private(set) var name: String? = Keychain.read()
    private(set) var errorMessage: String?

    func signIn(name: String, password: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return errorMessage = "Enter a name." }
        guard password == Self.samplePassword else {
            return errorMessage = "That password doesn’t match. Use \(Self.samplePassword)."
        }
        guard Keychain.save(name) else { return errorMessage = "Couldn’t save your sign-in. Try again." }
        errorMessage = nil
        self.name = name
    }

    func signOut() {
        Keychain.delete()
        name = nil
    }
}

private enum Keychain {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "dev.akidon0000.wis.Sample",
        kSecAttrAccount: "signed-in",
    ]

    static func read() -> String? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String) -> Bool {
        delete()
        return SecItemAdd(item.merging([kSecValueData: Data(value.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(item as CFDictionary)
    }
}
