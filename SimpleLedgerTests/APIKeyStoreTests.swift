import Foundation
import Security
import Testing
@testable import SimpleLedger

@MainActor
struct APIKeyStoreTests {
    private func service() -> String { "com.personal.SimpleLedger.tests.\(UUID().uuidString)" }
    private func token() -> String { UUID().uuidString + UUID().uuidString }

    @Test func realKeychainCreateReplaceReopenAndDelete() throws {
        let name = service()
        let store = KeychainAPIKeyStore(service: name)
        defer { try? store.deleteKey() }
        #expect(try !store.containsKey())
        #expect(try store.readKey() == nil)
        let first = token()
        try store.saveKey(first)
        #expect(try store.containsKey())
        let reopened = KeychainAPIKeyStore(service: name)
        let firstMatches = try reopened.readKey() == first
        #expect(firstMatches)
        let second = token()
        try reopened.saveKey(second)
        let replaced = try store.readKey() == second
        #expect(replaced)
        try reopened.deleteKey()
        #expect(try !store.containsKey())
        #expect(try store.readKey() == nil)
        try store.deleteKey()
    }

    @Test func realKeychainScopesReplacementAndDeletionToServiceAndAccount() throws {
        let name = service()
        let first = KeychainAPIKeyStore(service: name)
        let otherAccount = KeychainAPIKeyStore(service: name, account: UUID().uuidString)
        let otherService = KeychainAPIKeyStore(service: service())
        defer {
            try? first.deleteKey()
            try? otherAccount.deleteKey()
            try? otherService.deleteKey()
        }
        let firstValue = token(), secondValue = token(), thirdValue = token()
        try first.saveKey(firstValue)
        try otherAccount.saveKey(secondValue)
        try otherService.saveKey(thirdValue)
        try first.saveKey(token())
        try first.deleteKey()
        let otherAccountPreserved = try otherAccount.readKey() == secondValue
        let otherServicePreserved = try otherService.readKey() == thirdValue
        #expect(otherAccountPreserved)
        #expect(otherServicePreserved)
    }

    @Test func realKeychainAttributesRemainDeviceOnlyAndNonSynchronizingAfterUpdate() throws {
        let name = service()
        let store = KeychainAPIKeyStore(service: name)
        defer { try? store.deleteKey() }
        for _ in 0..<2 {
            try store.saveKey(token())
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: name,
                kSecAttrAccount as String: "api-key",
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecReturnAttributes as String: true
            ]
            var result: CFTypeRef?
            #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
            let attributes = try #require(result as? [String: Any])
            #expect(attributes[kSecAttrAccessible as String] as? String
                    == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
            #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
            #expect(attributes[kSecValueData as String] == nil)
        }
    }

    @Test func invalidReplacementNeverChangesSavedCredential() throws {
        let store = KeychainAPIKeyStore(service: service())
        defer { try? store.deleteKey() }
        let saved = token()
        try store.saveKey(saved)
        for value in ["", " ", "\n", "a b", "a\rb", "a\u{0}b", "中文", String(repeating: "a", count: 1025)] {
            #expect(throws: KeychainStoreError.invalidKey) { try store.saveKey(value) }
            let unchanged = try store.readKey() == saved
            #expect(unchanged)
        }
        try store.saveKey(String(repeating: "a", count: 1024))
        #expect(try store.readKey()?.utf8.count == 1024)
    }

    @Test func checkingPresenceNeverRequestsCredentialData() throws {
        var calls = 0
        var operations = KeychainOperations()
        operations.copyMatching = { query, output in
            calls += 1
            let values = query as NSDictionary
            #expect(values[kSecReturnData] as? Bool == false)
            #expect(output == nil)
            #expect(values[kSecValueData] == nil)
            return errSecSuccess
        }
        let store = KeychainAPIKeyStore(service: service(), operations: operations)
        #expect(try store.containsKey())
        #expect(calls == 1)
    }

    @Test func failedUpdateDoesNotAddOrDeleteExistingCredential() throws {
        var adds = 0, deletes = 0
        var operations = KeychainOperations()
        operations.update = { _, _ in errSecInteractionNotAllowed }
        operations.add = { _, _ in adds += 1; return errSecSuccess }
        operations.delete = { _ in deletes += 1; return errSecSuccess }
        let store = KeychainAPIKeyStore(service: service(), operations: operations)
        #expect(throws: KeychainStoreError.saveFailed) { try store.saveKey(token()) }
        #expect(adds == 0)
        #expect(deletes == 0)
    }

    @Test func failedAddIsReportedWithoutDeletingAnything() throws {
        var adds = 0, deletes = 0
        var operations = KeychainOperations()
        operations.update = { _, _ in errSecItemNotFound }
        operations.add = { _, _ in adds += 1; return errSecNotAvailable }
        operations.delete = { _ in deletes += 1; return errSecSuccess }
        let store = KeychainAPIKeyStore(service: service(), operations: operations)
        #expect(throws: KeychainStoreError.saveFailed) { try store.saveKey(token()) }
        #expect(adds == 1)
        #expect(deletes == 0)
    }

    @Test func failuresAndMalformedStoredDataUseOnlyStaticMessages() throws {
        var operations = KeychainOperations()
        operations.copyMatching = { _, _ in errSecInteractionNotAllowed }
        operations.delete = { _ in errSecInteractionNotAllowed }
        let store = KeychainAPIKeyStore(service: service(), operations: operations)
        #expect(throws: KeychainStoreError.readFailed) { try store.containsKey() }
        #expect(throws: KeychainStoreError.readFailed) { try store.readKey() }
        #expect(throws: KeychainStoreError.deleteFailed) { try store.deleteKey() }
        operations.copyMatching = { _, output in
            output?.pointee = Data([0xff, 0xfe]) as CFData
            return errSecSuccess
        }
        let malformed = KeychainAPIKeyStore(service: service(), operations: operations)
        #expect(throws: KeychainStoreError.readFailed) { try malformed.readKey() }
        #expect(KeychainStoreError.readFailed.errorDescription == "无法读取安全存储，请解锁设备后重试。")
        #expect(KeychainStoreError.saveFailed.errorDescription == "API Key 未能保存到安全存储，请解锁设备后重试。")
    }
}
