import Foundation
import Testing
@testable import SimpleLedger

@MainActor
struct OpenAISettingsTests {
    private final class MemoryKeyStore: APIKeyStore {
        var value: String?
        var reads = 0
        var writes = 0
        var fail = false
        func containsKey() throws -> Bool {
            if fail { throw Failure() }
            return value != nil
        }
        func readKey() throws -> String? {
            reads += 1
            if fail { throw Failure() }
            return value
        }
        func saveKey(_ key: String) throws {
            if fail { throw Failure() }
            value = key
            writes += 1
        }
        func deleteKey() throws {
            if fail { throw Failure() }
            value = nil
        }
    }

    private struct Failure: Error {}
    private struct EchoFailure: LocalizedError {
        let errorDescription: String?
    }

    private final class Tester: OpenAIConnectionTesting {
        var calls = 0
        var model: String?
        var error: Error?
        var waitsForCancellation = false
        func testConnection(apiKey: String, modelID: String) async throws {
            calls += 1
            model = modelID
            if waitsForCancellation {
                try await Task.sleep(for: .seconds(30))
            }
            if let error { throw error }
        }
    }

    private func withSettings(_ body: (OpenAISettings, MemoryKeyStore, Tester, UserDefaults) async throws -> Void) async throws {
        let suite = "Stage20SettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = MemoryKeyStore()
        let tester = Tester()
        let settings = OpenAISettings(keyStore: keys, defaults: defaults, tester: tester)
        try await body(settings, keys, tester, defaults)
    }

    @Test func openingAndSavingNeverReadsStoredSecretOrCallsNetwork() async throws {
        try await withSettings { settings, keys, tester, defaults in
            #expect(settings.keyInput.isEmpty)
            #expect(keys.reads == 0)
            #expect(!settings.hasSavedKey)
            #expect(settings.selectedModel == .mini)
            settings.keyInput = UUID().uuidString
            settings.save()
            #expect(settings.hasSavedKey)
            #expect(settings.keyInput.isEmpty)
            #expect(keys.writes == 1)
            #expect(keys.reads == 0)
            #expect(tester.calls == 0)
            #expect(!settings.messageIsError)
            let persisted = defaults.dictionaryRepresentation()
            let secret = try #require(keys.value)
            #expect(!persisted.values.contains { String(describing: $0).contains(secret) })
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == SupportedOpenAIModel.mini.rawValue)
        }
    }

    @Test func missingAndMalformedKeyCannotSaveOrTest() async throws {
        try await withSettings { settings, keys, tester, defaults in
            settings.testConnection()
            #expect(settings.message == "请先输入并保存 API Key。")
            settings.save()
            #expect(settings.message == "请先输入 API Key。")
            for input in [" \n", "ab cd", "ab\ncd", "密钥", String(repeating: "a", count: 1025)] {
                settings.keyInput = input
                settings.save()
                #expect(settings.messageIsError)
                #expect(settings.keyInput == input)
            }
            #expect(keys.writes == 0)
            #expect(tester.calls == 0)
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == nil)
        }
    }

    @Test func modelOnlySavePreservesKeyAndReloadNeverPopulatesSecret() async throws {
        try await withSettings { settings, keys, tester, defaults in
            let secret = UUID().uuidString
            settings.keyInput = "  \(secret)\n"
            settings.save()
            #expect(keys.value == secret)
            settings.selectedModel = .standard
            settings.testConnection()
            #expect(settings.message == "请先保存设置，再测试连接。")
            settings.save()
            #expect(keys.writes == 1)
            let reopened = OpenAISettings(keyStore: keys, defaults: defaults, tester: tester)
            #expect(reopened.selectedModel == .standard)
            #expect(reopened.hasSavedKey)
            #expect(reopened.keyInput.isEmpty)
            #expect(keys.reads == 0)
            #expect(tester.calls == 0)
        }
    }

    @Test func failedReplacementPreservesOldKeyModelAndDraft() async throws {
        try await withSettings { settings, keys, _, defaults in
            settings.keyInput = UUID().uuidString
            settings.save()
            let original = keys.value
            let replacement = UUID().uuidString
            settings.keyInput = replacement
            settings.selectedModel = .standard
            keys.fail = true
            settings.save()
            #expect(settings.messageIsError)
            #expect(settings.keyInput == replacement)
            #expect(keys.value == original)
            #expect(settings.savedModel == .mini)
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == SupportedOpenAIModel.mini.rawValue)
            keys.fail = false
            settings.save()
            #expect(keys.value == replacement)
            #expect(settings.keyInput.isEmpty)
        }
    }

    @Test func failedRemovalDoesNotReportSuccessAndRetryDeletes() async throws {
        try await withSettings { settings, keys, _, _ in
            settings.keyInput = UUID().uuidString
            settings.save()
            keys.fail = true
            settings.removeKey()
            #expect(settings.hasSavedKey)
            #expect(settings.messageIsError)
            #expect(keys.value != nil)
            keys.fail = false
            settings.removeKey()
            #expect(keys.value == nil)
            #expect(!settings.hasSavedKey)
            #expect(!settings.messageIsError)
            settings.testConnection()
            #expect(settings.message == "请先输入并保存 API Key。")
        }
    }

    @Test func unsupportedPersistedModelIsNeverDisplayedOrSent() async throws {
        try await withSettings { _, keys, tester, defaults in
            let unexpected = UUID().uuidString
            defaults.set(unexpected, forKey: OpenAISettings.modelPreferenceKey)
            keys.value = UUID().uuidString
            let settings = OpenAISettings(keyStore: keys, defaults: defaults, tester: tester)
            #expect(settings.selectedModel == .mini)
            #expect(settings.savedModel == nil)
            settings.testConnection()
            #expect(tester.calls == 0)
            #expect(settings.message == "请先保存设置，再测试连接。")
            settings.save()
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == SupportedOpenAIModel.mini.rawValue)
        }
    }

    @Test func explicitTestUsesSavedModelAndPreventsDuplicateRequests() async throws {
        try await withSettings { settings, keys, tester, _ in
            settings.keyInput = UUID().uuidString
            settings.selectedModel = .standard
            settings.save()
            settings.testConnection()
            settings.testConnection()
            #expect(settings.isTesting)
            for _ in 0..<100 where settings.isTesting { await Task.yield() }
            #expect(!settings.isTesting)
            #expect(tester.calls == 1)
            #expect(keys.reads == 1)
            #expect(tester.model == SupportedOpenAIModel.standard.rawValue)
            #expect(settings.message?.contains("连接成功") == true)
        }
    }

    @Test func arbitraryNetworkErrorCannotEchoCredentials() async throws {
        try await withSettings { settings, keys, tester, _ in
            let secret = UUID().uuidString
            settings.keyInput = secret
            settings.save()
            tester.error = EchoFailure(errorDescription: "Authorization Bearer \(secret)")
            settings.testConnection()
            for _ in 0..<100 where settings.isTesting { await Task.yield() }
            #expect(settings.messageIsError)
            #expect(settings.message == "连接失败，请稍后重试。")
            #expect(settings.message?.contains(secret) == false)
            #expect(keys.value == secret)
        }
    }

    @Test func readFailureAndUnsavedKeyNeverSendRequest() async throws {
        try await withSettings { settings, keys, tester, _ in
            settings.keyInput = UUID().uuidString
            settings.save()
            settings.keyInput = UUID().uuidString
            settings.testConnection()
            #expect(settings.message == "请先保存设置，再测试连接。")
            settings.keyInput = ""
            keys.fail = true
            settings.testConnection()
            #expect(settings.message == "无法读取 API Key，请解锁设备后重试。")
            #expect(tester.calls == 0)
            #expect(!settings.isTesting)
        }
    }

    @Test func leavingCancelsTestDiscardsDraftAndRejectsLateResult() async throws {
        try await withSettings { settings, _, tester, _ in
            settings.keyInput = UUID().uuidString
            settings.save()
            tester.waitsForCancellation = true
            settings.testConnection()
            for _ in 0..<100 where tester.calls == 0 { await Task.yield() }
            settings.cancelTest()
            #expect(!settings.isTesting)
            #expect(settings.message == "已取消连接测试。")
            settings.keyInput = UUID().uuidString
            settings.leaveScreen()
            for _ in 0..<10 { await Task.yield() }
            #expect(settings.keyInput.isEmpty)
            #expect(settings.message == nil)
            #expect(settings.hasSavedKey)
        }
    }
}
