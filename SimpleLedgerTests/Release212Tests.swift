import Foundation
import Testing
@testable import SimpleLedger

/// 2.12: per-provider model lists with a custom model name, Qwen (Model Studio)
/// with regions, a custom OpenAI-compatible provider, one shared Chat
/// Completions request path, and one automatic resend when a provider without
/// strict schema returns JSON that fails local validation. No network requests.
@MainActor
struct Release212Tests {
    private final class MemoryKeyStore: APIKeyStore {
        var value: String?
        func containsKey() throws -> Bool { value != nil }
        func readKey() throws -> String? { value }
        func saveKey(_ key: String) throws { value = key }
        func deleteKey() throws { value = nil }
    }

    @MainActor private final class KeyRing {
        var stores: [AIProvider: MemoryKeyStore] = [:]
        func store(_ provider: AIProvider) -> MemoryKeyStore {
            if let store = stores[provider] { return store }
            let store = MemoryKeyStore()
            stores[provider] = store
            return store
        }
    }

    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async throws {
        let suite = "Release212Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(defaults)
    }

    private func settings(_ defaults: UserDefaults, ring: KeyRing) -> AISettings {
        AISettings(keyStores: { ring.store($0) }, defaults: defaults, tester: Stage20OfflineConnectionTester())
    }

    private let source = RawEntrySourceSnapshot(
        id: UUID(), originalText: "现金减5.8 午饭",
        createdAt: ISO8601DateFormatter().date(from: "2026-11-19T04:00:00Z")!)

    private var validCandidateJSON: String {
        #"{"candidates":[{"transactionDate":"2026-11-19","type":"personalExpense","category":"meal","description":"午饭","actualAmount":"-5.80","amountBasis":"sgd","paymentMethod":null,"movements":[],"merchantOrLocation":null,"notes":null,"sourceExcerpt":"现金减5.8 午饭","ambiguities":[],"currency":null,"currencyText":null}],"ambiguities":[]}"#
    }

    private func chatReply(_ content: String) -> [String: Any] {
        ["object": "chat.completion",
         "choices": [["index": 0, "finish_reason": "stop",
                      "message": ["role": "assistant", "content": content]]]]
    }

    private func http(_ request: URLRequest, status: Int = 200, json: Any) throws -> (Data, URLResponse) {
        (try JSONSerialization.data(withJSONObject: json),
         HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    }

    private func key() -> MemoryKeyStore {
        let store = MemoryKeyStore()
        store.value = "test-" + UUID().uuidString
        return store
    }

    // MARK: Upgrade and stored names

    @Test func storedNamesOfExistingProvidersAreUnchanged() {
        #expect(AIProvider.openAI.rawValue == "openai" && AIProvider.deepSeek.rawValue == "deepseek"
                && AIProvider.claude.rawValue == "anthropic")
        #expect(AIProvider.openAI.keychainService == "com.personal.SimpleLedger.openai")
        #expect(AIProvider.deepSeek.keychainService == "com.personal.SimpleLedger.deepseek")
        #expect(AIProvider.claude.keychainService == "com.personal.SimpleLedger.anthropic")
        #expect(AIProvider.openAI.modelPreferenceKey == "openai.supportedModelID")
        #expect(AIProvider.deepSeek.modelPreferenceKey == "ai.model.deepseek")
        #expect(AIProvider.claude.modelPreferenceKey == "ai.model.anthropic")
        #expect(AIProvider.providerPreferenceKey == "ai.providerID")
        // Endpoints of existing providers are exactly the pre-2.12 ones.
        #expect(AIProvider.openAI.parsingEndpoint()?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(AIProvider.deepSeek.parsingEndpoint()?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(AIProvider.claude.parsingEndpoint()?.absoluteString == "https://api.anthropic.com/v1/messages")
        let services = AIProvider.allCases.map(\.keychainService)
        #expect(Set(services).count == services.count)
        for provider in AIProvider.allCases where !provider.defaultModel.isEmpty {
            #expect(provider.profile.presetModels.first == provider.defaultModel)
            #expect(provider.profile.presetModels.allSatisfy { provider.isValidModel($0) })
        }
    }

    @Test func upgradedSettingsOfEveryProviderAreKept() async throws {
        try await withDefaults { defaults in
            defaults.set("deepseek", forKey: "ai.providerID")
            defaults.set("deepseek-v4-pro", forKey: "ai.model.deepseek")
            defaults.set("gpt-5.4-mini", forKey: "openai.supportedModelID")
            defaults.set("claude-sonnet-5-5", forKey: "ai.model.anthropic")
            let ring = KeyRing()
            ring.store(.deepSeek).value = "deepseek-key"
            ring.store(.openAI).value = "openai-key"
            let settings = settings(defaults, ring: ring)
            #expect(settings.savedProvider == .deepSeek)
            #expect(settings.modelInput == "deepseek-v4-pro" && !settings.usesCustomModel)
            #expect(settings.hasSavedKey && !settings.hasUnsavedChanges)
            settings.selectedProvider = .openAI
            #expect(settings.modelInput == "gpt-5.4-mini" && settings.usesCustomModel && settings.hasSavedKey)
            settings.selectedProvider = .claude
            #expect(settings.modelInput == "claude-sonnet-5-5" && !settings.hasSavedKey)
            #expect(ring.store(.deepSeek).value == "deepseek-key" && ring.store(.openAI).value == "openai-key")
        }
    }

    // MARK: Switching providers

    @Test func switchingProvidersNeverMixesKeysOrModels() async throws {
        try await withDefaults { defaults in
            let ring = KeyRing()
            let settings = settings(defaults, ring: ring)
            settings.keyInput = "openai-key-1"
            settings.modelPickerSelection = "gpt-6.2-astra"
            settings.save()
            #expect(settings.savedProvider == .openAI)

            settings.selectedProvider = .qwen
            #expect(!settings.hasSavedKey)
            #expect(settings.modelInput == "qwen-plus" && settings.regionInput == "singapore")
            settings.regionInput = "beijing"
            settings.modelPickerSelection = "qwen-flash"
            settings.keyInput = "qwen-key-1"
            settings.save()
            #expect(settings.message == "设置已保存到本机，尚未测试连接。")

            settings.selectedProvider = .openAI
            #expect(settings.hasSavedKey && settings.modelInput == "gpt-6.2-astra")
            #expect(ring.store(.openAI).value == "openai-key-1")
            #expect(ring.store(.qwen).value == "qwen-key-1")
            #expect(defaults.string(forKey: "openai.supportedModelID") == "gpt-6.2-astra")
            #expect(defaults.string(forKey: "ai.model.qwen") == "qwen-flash")
            #expect(defaults.string(forKey: "ai.qwen.region") == "beijing")
            #expect(AIProvider.qwen.parsingEndpoint(in: defaults)?.absoluteString
                    == "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions")
            // No key ever lands in ordinary preferences.
            let stored = defaults.dictionaryRepresentation().values.compactMap { $0 as? String }
            #expect(!stored.contains { $0.contains("openai-key-1") || $0.contains("qwen-key-1") })
        }
    }

    // MARK: Custom model name and custom provider

    @Test func customModelNameIsSavedAndReloaded() async throws {
        try await withDefaults { defaults in
            let ring = KeyRing()
            let settings = settings(defaults, ring: ring)
            settings.selectedProvider = .deepSeek
            settings.modelPickerSelection = AISettings.customModelTag
            #expect(settings.usesCustomModel)
            settings.modelInput = "  deepseek-v4.1-flash-1017 "
            settings.keyInput = "deepseek-key"
            settings.save()
            #expect(defaults.string(forKey: "ai.model.deepseek") == "deepseek-v4.1-flash-1017")
            let reloaded = self.settings(defaults, ring: ring)
            #expect(reloaded.selectedProvider == .deepSeek)
            #expect(reloaded.usesCustomModel && reloaded.modelInput == "deepseek-v4.1-flash-1017")
            reloaded.modelPickerSelection = "deepseek-flash"
            #expect(!reloaded.usesCustomModel && reloaded.hasUnsavedChanges)
            reloaded.modelInput = "sk-pasted-key"
            reloaded.modelPickerSelection = AISettings.customModelTag
            reloaded.save()
            #expect(reloaded.messageIsError)
            #expect(defaults.string(forKey: "ai.model.deepseek") == "deepseek-v4.1-flash-1017")
        }
    }

    @Test func customProviderNeedsHTTPSBaseURLAndAcceptsSlashModels() async throws {
        try await withDefaults { defaults in
            let ring = KeyRing()
            let settings = settings(defaults, ring: ring)
            settings.selectedProvider = .custom
            #expect(settings.modelChoices.isEmpty && settings.modelInput.isEmpty)
            settings.modelInput = "moonshotai/kimi-k2.6"
            settings.keyInput = "custom-key"
            for bad in ["", "http://api.moonshot.cn/v1", "https://user:pw@api.x.com/v1",
                        "https://api.x.com/v1?key=1", "api.x.com/v1"] {
                settings.baseURLInput = bad
                settings.save()
                #expect(settings.messageIsError, "\(bad)")
                #expect(defaults.string(forKey: "ai.providerID") == nil)
            }
            settings.baseURLInput = "https://api.moonshot.cn/v1/chat/completions/"
            settings.save()
            #expect(!settings.messageIsError)
            #expect(defaults.string(forKey: "ai.custom.baseURL") == "https://api.moonshot.cn/v1")
            #expect(AIProvider.custom.parsingEndpoint(in: defaults)?.absoluteString
                    == "https://api.moonshot.cn/v1/chat/completions")
            #expect(AIProvider.custom.savedModel(in: defaults) == "moonshotai/kimi-k2.6")
            // A slash is never allowed where the model becomes part of a URL.
            #expect(!AIProvider.openAI.isValidModel("a/b") && !AIProvider.claude.isValidModel("a/b"))
        }
    }

    @Test func customProviderWithoutBaseURLFailsBeforeAnyRequest() async throws {
        try await withDefaults { defaults in
            var calls = 0
            let parser = AITransactionParser(keyStore: key(), transport: { request in
                calls += 1
                return try http(request, json: chatReply(validCandidateJSON))
            }, defaults: defaults)
            await #expect(throws: ParsingError.missingBaseURL) {
                _ = try await parser.parse(source: source, accounts: [], modelID: "kimi-k2.6", provider: .custom)
            }
            #expect(calls == 0)
        }
    }

    // MARK: Shared Chat Completions request

    @Test func qwenUsesSharedChatRequestWithThinkingOffAndSamePrompt() async throws {
        try await withDefaults { defaults in
            defaults.set("hongkong", forKey: "ai.qwen.region")
            var seen: [URLRequest] = []
            let store = key()
            let parser = AITransactionParser(keyStore: store, transport: { request in
                seen.append(request)
                return try http(request, json: chatReply(validCandidateJSON))
            }, defaults: defaults)
            let group = try await parser.parse(source: source, accounts: [], modelID: "qwen-plus", provider: .qwen)
            #expect(group.candidates.first?.actualAmountCents == -580)
            let request = try #require(seen.first)
            #expect(seen.count == 1)
            #expect(request.url?.absoluteString
                    == "https://cn-hongkong.dashscope.aliyuncs.com/compatible-mode/v1/chat/completions")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(store.value!)")
            let json = try body(request)
            #expect(json["enable_thinking"] as? Bool == false)
            #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_object")
            let messages = try #require(json["messages"] as? [[String: Any]])
            // Same parsing prompt for every provider (contains the word JSON, required by json_object).
            #expect(messages[0]["content"] as? String == ParsingContract.promptOnlyInstructions)
            #expect(ParsingContract.promptOnlyInstructions.contains("JSON"))
            // DeepSeek's body stays as before: no Qwen-only switch.
            let deepSeek = try JSONSerialization.jsonObject(with: ParsingContract.requestBody(
                provider: .deepSeek, source: source, accounts: [], modelID: "deepseek-flash")) as? [String: Any]
            #expect(deepSeek?["enable_thinking"] == nil)
            let custom = try JSONSerialization.jsonObject(with: ParsingContract.requestBody(
                provider: .custom, source: source, accounts: [], modelID: "glm-5.1")) as? [String: Any]
            #expect((custom?["messages"] as? [[String: Any]])?.first?["content"] as? String
                    == ParsingContract.promptOnlyInstructions)
        }
    }

    // MARK: json_object path and one resend

    @Test func invalidJSONIsResentOnceThenSucceeds() async throws {
        try await withDefaults { defaults in
            var calls = 0
            let parser = AITransactionParser(keyStore: key(), transport: { request in
                calls += 1
                let content = calls == 1 ? #"{"items":[]}"# : validCandidateJSON
                return try http(request, json: chatReply(content))
            }, defaults: defaults)
            let group = try await parser.parse(source: source, accounts: [], modelID: "qwen-plus", provider: .qwen)
            #expect(calls == 2)
            #expect(group.candidates.count == 1)
        }
    }

    @Test func secondInvalidResultGoesToNormalFailure() async throws {
        try await withDefaults { defaults in
            var calls = 0
            // Valid JSON, wrong field type: amount is not a decimal string.
            let wrongType = #"{"candidates":[{"description":"午饭","actualAmount":"五块八","sourceExcerpt":"午饭"}],"ambiguities":[]}"#
            let parser = AITransactionParser(keyStore: key(), transport: { request in
                calls += 1
                return try http(request, json: chatReply(calls == 1 ? "不是 JSON" : wrongType))
            }, defaults: defaults)
            await #expect(throws: ParsingError.self) {
                _ = try await parser.parse(source: source, accounts: [], modelID: "deepseek-flash", provider: .deepSeek)
            }
            #expect(calls == 2)
        }
    }

    /// 提示词 1.0 (2026-12-06, 用户确认): OpenAI is now resent once on a bad
    /// format too, like every other provider.
    @Test func openAIStrictSchemaIsNeverResent() async throws {
        var calls = 0
        let parser = AITransactionParser(keyStore: key()) { request in
            calls += 1
            let body: [String: Any] = [
                "object": "response", "status": "completed", "error": NSNull(), "incomplete_details": NSNull(),
                "output": [["type": "message", "role": "assistant", "status": "completed",
                            "content": [["type": "output_text", "text": "{}"]]]]]
            return try http(request, json: body)
        }
        await #expect(throws: ParsingError.invalidResponse) {
            _ = try await parser.parse(source: source, accounts: [], modelID: "gpt-6.2-sol", provider: .openAI)
        }
        #expect(calls == 2)
        #expect(AITransactionParser.retriesInvalidContent(.openAI))
        #expect(AITransactionParser.retriesInvalidContent(.claude) && AITransactionParser.retriesInvalidContent(.custom))
    }

    @Test func httpErrorsAreNotResent() async throws {
        try await withDefaults { defaults in
            var calls = 0
            let parser = AITransactionParser(keyStore: key(), transport: { request in
                calls += 1
                return try http(request, status: 401, json: ["error": ["code": "invalid_api_key"]])
            }, defaults: defaults)
            await #expect(throws: ParsingError.regionKeyRejected) {
                _ = try await parser.parse(source: source, accounts: [], modelID: "qwen-plus", provider: .qwen)
            }
            #expect(calls == 1)
        }
    }

    // MARK: Error messages

    @Test func errorsAreExplainedInChinese() {
        let arrears = #"{"error":{"code":"Arrearage","message":"Access denied, please make sure your account is in good standing."}}"#
        #expect(AITransactionParser.classifyRejected(Data(arrears.utf8)) == .insufficientBalance)
        let thinking = #"{"error":{"message":"The value of the enable_thinking parameter is restricted to True."}}"#
        #expect(AITransactionParser.classifyRejected(Data(thinking.utf8)) == .unsupportedParameter)
        let missing = #"{"error":{"code":"model_not_found","message":"The model `qwen-plux` does not exist"}}"#
        #expect(AITransactionParser.classifyRejected(Data(missing.utf8)) == .modelUnavailable)
        #expect(AITransactionParser.parsingError(from: URLError(.notConnectedToInternet)) == .networkUnavailable)
        #expect(ParsingError.regionKeyRejected.errorDescription?.contains("地域") == true)
        #expect(ParsingError.missingBaseURL.errorDescription?.contains("Base URL") == true)
        for error in [ParsingError.authenticationFailed, .modelUnavailable, .networkUnavailable,
                      .insufficientBalance, .rateLimited, .regionKeyRejected] {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    // MARK: Connection test

    @Test func qwenConnectionPingUsesRegionAndThinkingOff() async throws {
        try await withDefaults { defaults in
            defaults.set("singapore", forKey: "ai.qwen.region")
            var seen: [URLRequest] = []
            final class Status { var code = 200 }
            let status = Status()
            let tester = AIConnectionTester(transport: { request in
                seen.append(request)
                return try http(request, status: status.code, json: chatReply("pong"))
            }, defaults: defaults)
            try await tester.testConnection(apiKey: "qwen-key", modelID: "qwen-plus", provider: .qwen)
            let request = try #require(seen.first)
            #expect(request.url?.absoluteString
                    == "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions")
            let json = try body(request)
            #expect(json["max_tokens"] as? Int == 1 && json["enable_thinking"] as? Bool == false)
            status.code = 401
            await #expect(throws: AIConnectionError.regionKeyRejected) {
                try await tester.testConnection(apiKey: "qwen-key", modelID: "qwen-plus", provider: .qwen)
            }
            status.code = 400
            await #expect(throws: AIConnectionError.modelUnavailable) {
                try await tester.testConnection(apiKey: "qwen-key", modelID: "qwen-plux", provider: .qwen)
            }
        }
    }

    @Test func customConnectionNeedsSavedBaseURL() async throws {
        try await withDefaults { defaults in
            var calls = 0
            let tester = AIConnectionTester(transport: { request in
                calls += 1
                return try http(request, json: ["choices": [["message": ["content": "pong"]]]])
            }, defaults: defaults)
            await #expect(throws: AIConnectionError.missingBaseURL) {
                try await tester.testConnection(apiKey: "k", modelID: "glm-5.1", provider: .custom)
            }
            #expect(calls == 0)
            defaults.set("https://open.bigmodel.cn/api/paas/v4", forKey: "ai.custom.baseURL")
            try await tester.testConnection(apiKey: "k", modelID: "glm-5.1", provider: .custom)
            #expect(calls == 1)
        }
    }
}
