import Foundation
import Security

@MainActor
protocol APIKeyStore {
    func containsKey() throws -> Bool
    func readKey() throws -> String?
    func saveKey(_ key: String) throws
    func deleteKey() throws
}

enum KeychainStoreError: LocalizedError, Equatable {
    case invalidKey
    case readFailed
    case saveFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .invalidKey: String(localized: "API Key 格式无效，请检查是否包含空格或换行。")
        case .readFailed: String(localized: "无法读取钥匙串，请解锁设备后重试。")
        case .saveFailed: String(localized: "API Key 未能保存到钥匙串，请解锁设备后重试。")
        case .deleteFailed: String(localized: "API Key 未能删除，请解锁设备后重试。")
        }
    }
}

/// The small boundary allows failures to be verified without changing real credentials.
@MainActor
struct KeychainOperations {
    var copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    var update: (CFDictionary, CFDictionary) -> OSStatus = SecItemUpdate
    var add: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemAdd
    var delete: (CFDictionary) -> OSStatus = SecItemDelete
}

@MainActor
final class KeychainAPIKeyStore: APIKeyStore {
    private let service: String
    private let account: String
    private let operations: KeychainOperations

    init(service: String = "com.personal.SimpleLedger.openai",
         account: String = "api-key",
         operations: KeychainOperations? = nil) {
        self.service = service
        self.account = account
        self.operations = operations ?? KeychainOperations()
    }

    private var itemQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    func containsKey() throws -> Bool {
        var query = itemQuery
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = false
        let status = operations.copyMatching(query as CFDictionary, nil)
        switch status {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw KeychainStoreError.readFailed
        }
    }

    func readKey() throws -> String? {
        var query = itemQuery
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), Self.isValidKey(key) else {
            throw KeychainStoreError.readFailed
        }
        return key
    }

    func saveKey(_ key: String) throws {
        guard Self.isValidKey(key) else { throw KeychainStoreError.invalidKey }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        // A failed replacement must not delete the previous credential.
        let status = operations.update(itemQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainStoreError.saveFailed }
        let item = itemQuery.merging(attributes) { _, new in new }
        guard operations.add(item as CFDictionary, nil) == errSecSuccess else {
            throw KeychainStoreError.saveFailed
        }
    }

    func deleteKey() throws {
        let status = operations.delete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.deleteFailed
        }
    }

    static func isValidKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 1024
            && key.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
    }
}
