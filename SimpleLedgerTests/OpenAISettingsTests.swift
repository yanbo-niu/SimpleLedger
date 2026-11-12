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
        var provider: AIProvider?
        var error: Error?
        var waitsForCancellation = false
        func testConnection(apiKey: String, modelID: String, provider: AIProvider) async throws {
            calls += 1
            model = modelID
            self.provider = provider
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
            #expect(settings.modelInput == "gpt-5.4-mini")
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
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == "gpt-5.4-mini")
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
            settings.modelInput = "gpt-5.4"
            settings.testConnection()
            #expect(settings.message == "请先保存设置，再测试连接。")
            settings.save()
            #expect(keys.writes == 1)
            let reopened = OpenAISettings(keyStore: keys, defaults: defaults, tester: tester)
            #expect(reopened.modelInput == "gpt-5.4")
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
            settings.modelInput = "gpt-5.4"
            keys.fail = true
            settings.save()
            #expect(settings.messageIsError)
            #expect(settings.keyInput == replacement)
            #expect(keys.value == original)
            #expect(settings.savedModel == "gpt-5.4-mini")
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == "gpt-5.4-mini")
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
            let unexpected = "gpt-5.4-mini/../responses?key=value"
            defaults.set(unexpected, forKey: OpenAISettings.modelPreferenceKey)
            keys.value = UUID().uuidString
            let settings = OpenAISettings(keyStore: keys, defaults: defaults, tester: tester)
            #expect(settings.modelInput == "gpt-5.4-mini")
            #expect(settings.savedModel == nil)
            settings.testConnection()
            #expect(tester.calls == 0)
            #expect(settings.message == "请先保存设置，再测试连接。")
            settings.save()
            #expect(defaults.string(forKey: OpenAISettings.modelPreferenceKey) == "gpt-5.4-mini")
        }
    }

    @Test func explicitTestUsesSavedModelAndPreventsDuplicateRequests() async throws {
        try await withSettings { settings, keys, tester, _ in
            settings.keyInput = UUID().uuidString
            settings.modelInput = "gpt-5.4"
            settings.save()
            settings.testConnection()
            settings.testConnection()
            #expect(settings.isTesting)
            for _ in 0..<100 where settings.isTesting { await Task.yield() }
            #expect(!settings.isTesting)
            #expect(tester.calls == 1)
            #expect(keys.reads == 1)
            #expect(tester.model == "gpt-5.4")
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

    // MARK: - 2.2 providers

    private func withProviderSettings(_ body: (OpenAISettings, [AIProvider: MemoryKeyStore], Tester, UserDefaults) async throws -> Void) async throws {
        let suite = "AIProviderSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stores = Dictionary(uniqueKeysWithValues: AIProvider.allCases.map { ($0, MemoryKeyStore()) })
        let tester = Tester()
        let settings = OpenAISettings(keyStores: { stores[$0]! }, defaults: defaults, tester: tester)
        try await body(settings, stores, tester, defaults)
    }

    @Test func legacyOpenAIConfigurationNeedsNoReentryAfterUpgrade() async throws {
        let suite = "AIProviderLegacy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Exactly what a pre-2.2 install stored: no provider, the old model key,
        // and the key in the original OpenAI Keychain item.
        defaults.set("gpt-5.4", forKey: "openai.supportedModelID")
        let legacyStore = MemoryKeyStore()
        legacyStore.value = UUID().uuidString
        var requested: [AIProvider] = []
        let tester = Tester()
        let settings = OpenAISettings(keyStores: { requested.append($0); return legacyStore },
                                      defaults: defaults, tester: tester)
        #expect(AIProvider.openAI.keychainService == "com.personal.SimpleLedger.openai")
        #expect(settings.selectedProvider == .openAI)
        #expect(settings.savedProvider == .openAI)
        #expect(settings.modelInput == "gpt-5.4")
        #expect(settings.savedModel == "gpt-5.4")
        #expect(settings.hasSavedKey)
        #expect(!settings.hasUnsavedChanges)
        #expect(requested.allSatisfy { $0 == .openAI })
        // Transcription reads the same values without any migration write.
        #expect(AIProvider.saved(in: defaults) == .openAI)
        #expect(AIProvider.saved(in: defaults).savedModel(in: defaults) == "gpt-5.4")
        #expect(defaults.string(forKey: AIProvider.providerPreferenceKey) == nil)
        settings.testConnection()
        for _ in 0..<100 where settings.isTesting { await Task.yield() }
        #expect(tester.calls == 1)
        #expect(tester.provider == .openAI)
        #expect(tester.model == "gpt-5.4")
        #expect(settings.message?.contains("连接成功") == true)
    }

    @Test func eachProviderKeepsItsOwnKeyAndModel() async throws {
        try await withProviderSettings { settings, stores, tester, defaults in
            let openAIKey = UUID().uuidString
            settings.keyInput = openAIKey
            settings.save()
            settings.selectedProvider = .deepSeek
            #expect(settings.modelInput == "deepseek-flash")
            #expect(!settings.hasSavedKey)
            #expect(settings.hasUnsavedChanges)
            let deepSeekKey = UUID().uuidString
            settings.keyInput = deepSeekKey
            settings.save()
            #expect(stores[.deepSeek]?.value == deepSeekKey)
            #expect(stores[.openAI]?.value == openAIKey)
            #expect(defaults.string(forKey: AIProvider.providerPreferenceKey) == "deepseek")
            #expect(AIProvider.saved(in: defaults).savedModel(in: defaults) == "deepseek-flash")
            settings.testConnection()
            for _ in 0..<100 where settings.isTesting { await Task.yield() }
            #expect(tester.provider == .deepSeek)
            #expect(tester.model == "deepseek-flash")

            settings.selectedProvider = .claude
            #expect(settings.modelInput == "claude-opus-5-5")
            settings.modelInput = "claude-haiku-5-5"
            settings.keyInput = UUID().uuidString
            settings.save()
            let reopened = OpenAISettings(keyStores: { stores[$0]! }, defaults: defaults, tester: tester)
            #expect(reopened.selectedProvider == .claude)
            #expect(reopened.modelInput == "claude-haiku-5-5")
            #expect(reopened.hasSavedKey)
            // Switching back shows the earlier provider's saved model and key status.
            reopened.selectedProvider = .openAI
            #expect(reopened.modelInput == "gpt-5.4-mini")
            #expect(reopened.hasSavedKey)
        }
    }

    @Test func unsafeModelNamesAreNeverSaved() async throws {
        try await withProviderSettings { settings, stores, _, defaults in
            settings.keyInput = UUID().uuidString
            for model in ["", "  ", "gpt 5", "gpt-5.4-mini/../x", "a?b=c", "sk-abcdef123",
                          "模型", String(repeating: "a", count: 65)] {
                settings.modelInput = model
                settings.save()
                #expect(settings.messageIsError)
            }
            #expect(stores[.openAI]?.writes == 0)
            #expect(defaults.string(forKey: AIProvider.openAI.modelPreferenceKey) == nil)
            settings.modelInput = " gpt-5.5 "
            settings.save()
            #expect(!settings.messageIsError)
            #expect(defaults.string(forKey: AIProvider.openAI.modelPreferenceKey) == "gpt-5.5")
        }
    }

    @Test func leavingDiscardsUnsavedProviderSwitch() async throws {
        try await withProviderSettings { settings, _, _, _ in
            settings.keyInput = UUID().uuidString
            settings.save()
            settings.selectedProvider = .claude
            settings.leaveScreen()
            #expect(settings.selectedProvider == .openAI)
            #expect(settings.modelInput == "gpt-5.4-mini")
            #expect(settings.hasSavedKey)
        }
    }
}
