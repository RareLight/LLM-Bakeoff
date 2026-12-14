import Foundation
import Security

enum CredentialError: LocalizedError {
    case status(OSStatus)
    var errorDescription: String? {
        if case .status(let code) = self {
            return SecCopyErrorMessageString(code, nil) as String? ?? "Keychain error \(code)."
        }
        return nil
    }
}

struct CredentialStore {
    private let service = "local.llmbakeoff.credentials"

    func unslothToken(for endpoint: RuntimeEndpoint) throws -> String? {
        if let saved = try read(account: unslothAccount(for: endpoint)) { return saved }
        let env = ProcessInfo.processInfo.environment
        let configured = env["UNSLOTH_TOKEN_URL"] ?? "http://127.0.0.1:8888"
        guard (try? RuntimeEndpoint(configured).origin) == endpoint.origin else { return nil }
        return env["UNSLOTH_TOKEN"]
    }

    func unslothAccount(for endpoint: RuntimeEndpoint) -> String { "unsloth@" + endpoint.origin }

    // Settings only needs to know whether the item exists. Request its contents at inference time.
    func contains(account: String) throws -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw CredentialError.status(status) }
        return true
    }

    func read(account: String) throws -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialError.status(status) }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw CredentialError.status(errSecDecode)
        }
        return value
    }

    func save(_ value: String, account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialError.status(status) }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            let status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard status == errSecSuccess else { throw CredentialError.status(status) }
        } else if update != errSecSuccess { throw CredentialError.status(update) }
    }
}
