import Foundation
import Testing
@testable import SimpleLedger

/// 2.11: OpenAI default model gpt-6.2-sol, a fixed model list in settings,
/// low reasoning effort, and a clear message when a model rejects a parameter.
@MainActor
struct Release211Tests {
    private final class MemoryKeyStore: APIKeyStore {
        var value: String?
        func containsKey() throws -> Bool { value != nil }
        func readKey() throws -> String? { value }
        func saveKey(_ key: String) throws { value = key }
        func deleteKey() throws { value = nil }
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "Release211Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    private func settings(_ defaults: UserDefaults, keys: MemoryKeyStore? = nil) -> AISettings {
        AISettings(keyStore: keys ?? MemoryKeyStore(), defaults: defaults, tester: Stage20OfflineConnectionTester())
    }

    @Test func freshInstallDefaultsToSolAndOffersFourModels() throws {
        try withDefaults { defaults in
            #expect(AIProvider.openAI.defaultModel == "gpt-6.2-sol")
            let settings = settings(defaults)
            #expect(settings.modelInput == "gpt-6.2-sol")
            #expect(settings.modelChoices == ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-5.4"])
            #expect(AIProvider.openAIModelChoices.allSatisfy { AIProvider.isValidModelID($0) })
        }
    }

    @Test func upgradedInstallKeepsSavedModelAndStillOffersIt() throws {
        try withDefaults { defaults in
            defaults.set("gpt-5.4-mini", forKey: "openai.supportedModelID")
            defaults.set("openai", forKey: "ai.providerID")
            let keys = MemoryKeyStore()
            keys.value = UUID().uuidString
            let settings = settings(defaults, keys: keys)
            #expect(settings.modelInput == "gpt-5.4-mini")
            #expect(settings.savedModel == "gpt-5.4-mini")
            // 2.12: a saved model outside the list shows as "自定义模型名".
            #expect(settings.usesCustomModel)
            #expect(settings.modelPickerSelection == AISettings.customModelTag)
            #expect(!settings.hasUnsavedChanges)
            settings.modelInput = "gpt-6.2-astra"
            settings.save()
            #expect(defaults.string(forKey: "openai.supportedModelID") == "gpt-6.2-astra")
            #expect(settings.modelChoices.count == 4)
        }
    }

    /// 2.12: every provider except "自定义" now has a preset list.
    @Test func onlyCustomProviderHasNoModelList() throws {
        try withDefaults { defaults in
            let settings = settings(defaults)
            settings.selectedProvider = .deepSeek
            #expect(settings.modelChoices == ["deepseek-flash", "deepseek-v4-pro"])
            settings.selectedProvider = .claude
            #expect(settings.modelChoices.first == "claude-opus-5-5")
            settings.selectedProvider = .custom
            #expect(settings.modelChoices.isEmpty)
        }
    }

    @Test func openAIRequestUsesLowReasoningEffortOnly() throws {
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: "午饭 5.8",
                                            createdAt: Date(timeIntervalSince1970: 1_793_562_123))
        let body = try ParsingContract.requestBody(provider: .openAI, source: source, accounts: [],
                                                   modelID: "gpt-6.2-sol")
        let request = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(request["model"] as? String == "gpt-6.2-sol")
        #expect((request["reasoning"] as? [String: Any])?["effort"] as? String == "low")
        #expect(request["max_output_tokens"] as? Int == 16_000)
        #expect(request["temperature"] == nil)
        for provider in [AIProvider.deepSeek, .claude] {
            let other = try ParsingContract.requestBody(provider: provider, source: source, accounts: [],
                                                        modelID: provider.defaultModel)
            let json = try #require(try JSONSerialization.jsonObject(with: other) as? [String: Any])
            #expect(json["reasoning"] == nil)
        }
    }

    @Test func rejectedParameterGetsItsOwnMessage() {
        let bodies = [
            #"{"error":{"message":"Unsupported value: 'reasoning.effort' does not support 'low' with this model.","type":"invalid_request_error","param":"reasoning.effort","code":"unsupported_value"}}"#,
            #"{"error":{"message":"Unsupported parameter: 'temperature' is not supported with this model.","code":"unsupported_parameter"}}"#
        ]
        for body in bodies {
            #expect(AITransactionParser.classifyRejected(Data(body.utf8)) == .unsupportedParameter)
        }
        #expect(ParsingError.unsupportedParameter.errorDescription
                == "所选模型不支持当前请求参数，请在设置中换一个模型；原文未改动。")
        let missing = #"{"error":{"message":"The model `gpt-6.2-sun` does not exist","code":"model_not_found"}}"#
        #expect(AITransactionParser.classifyRejected(Data(missing.utf8)) == .modelUnavailable)
        let quota = #"{"error":{"code":"insufficient_quota"}}"#
        #expect(AITransactionParser.classifyRejected(Data(quota.utf8)) == .insufficientBalance)
    }
}
