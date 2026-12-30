import Foundation
import Security

enum KeychainError: LocalizedError, Equatable {
    case unexpectedStatus(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            let text = SecCopyErrorMessageString(status, nil) as String? ?? String(localized: "код \(status)")
            return String(localized: "Помилка Keychain: \(text)")
        case .invalidData:
            return String(localized: "Keychain повернув некоректні дані")
        }
    }
}

/// Паролі RDP у macOS Keychain (generic password). Ключ: проєкт + ВМ + користувач.
struct KeychainStore: Sendable {
    static let `default` = KeychainStore(service: "io.github.vitashka2001.iapconnect.rdp")

    let service: String
    /// Демо-режим: паролі лише в пам'яті, справжній Keychain не чіпаємо.
    private var memory: MemoryStorage?

    init(service: String) {
        self.service = service
    }

    static func inMemory() -> KeychainStore {
        var store = KeychainStore(service: "demo")
        store.memory = MemoryStorage()
        return store
    }

    private final class MemoryStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: String] = [:]

        subscript(account: String) -> String? {
            get { lock.withLock { items[account] } }
            set { lock.withLock { items[account] = newValue } }
        }
    }

    static func account(project: String, instance: String, username: String) -> String {
        "\(project)/\(instance)/\(username)"
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func setPassword(_ password: String, account: String, label: String? = nil) throws {
        if let memory {
            memory[account] = password
            return
        }
        let data = Data(password.utf8)
        let query = baseQuery(account: account)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            if let label { attributes[kSecAttrLabel as String] = label }
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(updateStatus)
        }
    }

    /// Читання пароля. macOS може показати запит доступу до Keychain (наприклад, після перезбирання програми).
    func password(account: String) throws -> String? {
        if let memory { return memory[account] }
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
                throw KeychainError.invalidData
            }
            return text
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Перевірка наявності без читання секрету (не викликає запит доступу).
    func hasPassword(account: String) -> Bool {
        if let memory { return memory[account] != nil }
        var query = baseQuery(account: account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func deletePassword(account: String) throws {
        if let memory {
            memory[account] = nil
            return
        }
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
