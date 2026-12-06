import Foundation
import Observation

/// Settings for the chosen AI provider: provider, model (preset or typed),
/// region / base URL where needed, and a per-provider Keychain key. Each
/// provider keeps its own model and key. Pre-2.2 installs (no provider saved)
/// resolve to OpenAI with their original Keychain item and model preference.
@MainActor
@Observable
final class AISettings {
    var keyInput = "" {
        didSet { message = nil }
    }
    var selectedProvider: AIProvider {
        didSet {
            guard selectedProvider != oldValue else { return }
            message = nil
            keyInput = ""
            loadDrafts()
            refreshKeyStatus()
        }
    }
    var modelInput: String {
        didSet { message = nil }
    }
    /// 2.12: true while the model is typed instead of picked from the presets.
    var usesCustomModel = false {
        didSet { message = nil }
    }
    /// 2.12: region ID for region-bound providers (Qwen).
    var regionInput = "" {
        didSet { message = nil }
    }
    /// 2.12: base URL typed for the custom provider.
    var baseURLInput = "" {
        didSet { message = nil }
    }
    private(set) var hasSavedKey = false
    private(set) var isTesting = false
    private(set) var message: String?
    private(set) var messageIsError = false
    private(set) var savedProvider: AIProvider?

    /// The pre-2.2 OpenAI model key, kept for upgraded installs.
    static let modelPreferenceKey = AIProvider.openAI.modelPreferenceKey
    private let keyStores: (AIProvider) -> any APIKeyStore
    private let defaults: UserDefaults
    private let tester: any AIConnectionTesting
    private var testTask: Task<Void, Never>?
    private var testID: UUID?

    init(keyStores: @escaping (AIProvider) -> any APIKeyStore, defaults: UserDefaults,
         tester: any AIConnectionTesting) {
        self.keyStores = keyStores
        self.defaults = defaults
        self.tester = tester
        let provider = AIProvider.saved(in: defaults)
        selectedProvider = provider
        let model = provider.savedModel(in: defaults)
        modelInput = model ?? provider.defaultModel
        // A provider counts as configured once its model has been saved.
        savedProvider = model == nil ? nil : provider
        loadDrafts()
        // Never load a stored key into a text field. Reading the page performs
        // no network request.
        refreshKeyStatus()
    }

    /// Model, region and base URL of the selected provider as saved (or defaults).
    private func loadDrafts() {
        let provider = selectedProvider
        modelInput = provider.savedModel(in: defaults) ?? provider.defaultModel
        usesCustomModel = !provider.profile.presetModels.contains(modelInput)
        regionInput = provider.savedRegion(in: defaults)?.id ?? ""
        baseURLInput = defaults.string(forKey: AIProvider.customBaseURLPreferenceKey) ?? ""
        message = nil
    }

    /// One store for every provider (used by tests).
    convenience init(keyStore: any APIKeyStore, defaults: UserDefaults,
                     tester: any AIConnectionTesting) {
        self.init(keyStores: { _ in keyStore }, defaults: defaults, tester: tester)
    }

    private var keyStore: any APIKeyStore { keyStores(selectedProvider) }
    private var trimmedModel: String { modelInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The saved model of the saved provider, for the settings summary row.
    var savedModel: String? { savedProvider?.savedModel(in: defaults) }

    var hasUnsavedChanges: Bool {
        !keyInput.isEmpty || selectedProvider != savedProvider
            || trimmedModel != selectedProvider.savedModel(in: defaults)
            || (!selectedProvider.profile.regions.isEmpty
                && defaults.string(forKey: selectedProvider.regionPreferenceKey) != regionInput)
            || (selectedProvider == .custom
                && trimmedBaseURL != (defaults.string(forKey: AIProvider.customBaseURLPreferenceKey) ?? ""))
    }

    private var trimmedBaseURL: String { baseURLInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Regions of the selected provider; empty when it is not region-bound.
    var regions: [AIRegion] { selectedProvider.profile.regions }

    func refreshKeyStatus() {
        do {
            hasSavedKey = try keyStore.containsKey()
        } catch {
            hasSavedKey = false
            show(String(localized: "无法读取钥匙串，请解锁设备后重试。"), isError: true)
        }
    }

    /// 2.12: preset models of the selected provider (default first). Empty for
    /// the custom provider, whose model is always typed.
    var modelChoices: [String] { selectedProvider.profile.presetModels }

    /// Tag of the "自定义模型名" row in the model list.
    static let customModelTag = "__custom_model__"

    /// Selection for the model list: a preset, or `customModelTag` while typing.
    var modelPickerSelection: String {
        get { usesCustomModel ? Self.customModelTag : modelInput }
        set {
            if newValue == Self.customModelTag {
                usesCustomModel = true
            } else {
                usesCustomModel = false
                modelInput = newValue
            }
        }
    }

    func resetModelToDefault() {
        modelInput = selectedProvider.defaultModel
        usesCustomModel = !modelChoices.contains(modelInput)
    }

    func save() {
        guard !isTesting else { return }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = trimmedModel
        let provider = selectedProvider
        guard provider.isValidModel(model) else {
            show(model.isEmpty ? String(localized: "请填写模型名。")
                 : (provider.profile.style == .chatCompletions
                    ? String(localized: "模型名格式无效，只能包含英文字母、数字和 . _ : - /，且不能是 API Key。")
                    : String(localized: "模型名格式无效，只能包含英文字母、数字和 . _ : -，且不能是 API Key。")), isError: true)
            return
        }
        var customBaseURL: String?
        if provider == .custom {
            guard let url = AIProvider.normalizedBaseURL(baseURLInput) else {
                show(String(localized: "Base URL 无效，请填写以 https:// 开头的完整地址，例如 https://api.example.com/v1。"), isError: true)
                return
            }
            customBaseURL = url.absoluteString
        }
        if !provider.profile.regions.isEmpty, !provider.profile.regions.contains(where: { $0.id == regionInput }) {
            show(String(localized: "请选择地域。"), isError: true)
            return
        }
        do {
            if !keyInput.isEmpty {
                guard KeychainAPIKeyStore.isValidKey(key) else {
                    show(String(localized: "API Key 格式无效，请粘贴完整密钥，勿包含空格或换行。"), isError: true)
                    return
                }
                try keyStore.saveKey(key)
                hasSavedKey = true
            } else {
                hasSavedKey = try keyStore.containsKey()
                guard hasSavedKey else {
                    show(String(localized: "请先输入 API Key。"), isError: true)
                    return
                }
            }
            // Only the provider ID, validated model name, region and base URL
            // enter ordinary preferences; the key stays in the Keychain.
            defaults.set(model, forKey: provider.modelPreferenceKey)
            if !provider.profile.regions.isEmpty {
                defaults.set(regionInput, forKey: provider.regionPreferenceKey)
            }
            if let customBaseURL {
                defaults.set(customBaseURL, forKey: AIProvider.customBaseURLPreferenceKey)
                baseURLInput = customBaseURL
            }
            defaults.set(provider.rawValue, forKey: AIProvider.providerPreferenceKey)
            savedProvider = provider
            modelInput = model
            usesCustomModel = !modelChoices.contains(model)
            keyInput = ""
            show(String(localized: "设置已保存到本机，尚未测试连接。"), isError: false)
        } catch {
            show(String(localized: "保存失败，输入已保留，请解锁设备后重试。"), isError: true)
        }
    }

    func removeKey() {
        guard !isTesting else { return }
        do {
            try keyStore.deleteKey()
            hasSavedKey = false
            keyInput = ""
            show(String(localized: "API Key 已从本机移除。"), isError: false)
        } catch {
            show(String(localized: "未能移除 API Key，请解锁设备后重试。"), isError: true)
        }
    }

    func testConnection() {
        guard !isTesting else { return }
        message = nil
        guard hasSavedKey else {
            show(String(localized: "请先输入并保存 API Key。"), isError: true)
            return
        }
        guard !hasUnsavedChanges, let provider = savedProvider,
              let model = provider.savedModel(in: defaults) else {
            show(String(localized: "请先保存设置，再测试连接。"), isError: true)
            return
        }
        let key: String
        do {
            guard let storedKey = try keyStore.readKey(), !storedKey.isEmpty else {
                hasSavedKey = false
                show(String(localized: "请先输入并保存 API Key。"), isError: true)
                return
            }
            key = storedKey
        } catch {
            show(String(localized: "无法读取 API Key，请解锁设备后重试。"), isError: true)
            return
        }
        let id = UUID()
        testID = id
        isTesting = true
        testTask = Task { [weak self, tester] in
            do {
                try await tester.testConnection(apiKey: key, modelID: model, provider: provider)
                guard !Task.isCancelled, let self, self.testID == id else { return }
                self.show(provider.connectionSuccessMessage, isError: false)
            } catch {
                guard !Task.isCancelled, let self, self.testID == id else { return }
                // Never surface arbitrary errors: they may contain headers or
                // an API response echoing a credential.
                self.show((error as? AIConnectionError)?.errorDescription
                          ?? String(localized: "连接失败，请稍后重试。"), isError: true)
            }
            guard let self, self.testID == id else { return }
            self.isTesting = false
            self.testTask = nil
            self.testID = nil
        }
    }

    func cancelTest() {
        testID = nil
        testTask?.cancel()
        testTask = nil
        if isTesting {
            isTesting = false
            show(String(localized: "已取消连接测试。"), isError: false)
        }
    }

    func leaveScreen() {
        cancelTest()
        keyInput = ""
        // An unsaved provider switch is a draft; the home rows show what is saved.
        if let savedProvider, selectedProvider != savedProvider {
            selectedProvider = savedProvider
        }
    }

    private func show(_ text: String, isError: Bool) {
        messageIsError = isError
        message = text
    }

    static func live() -> AISettings {
        #if DEBUG
        // UI tests get their own Keychain namespace and preferences. An
        // injected offline tester prevents accidental real network requests.
        if ProcessInfo.processInfo.arguments.contains("-stage20-settings-test"),
           ProcessInfo.processInfo.arguments.contains("-stage07-empty-ledger-test"),
           let value = ProcessInfo.processInfo.environment["STAGE20_SETTINGS_ID"],
           let id = UUID(uuidString: value),
           let defaults = UserDefaults(suiteName: "Stage20.\(id.uuidString)") {
            return AISettings(
                keyStores: { KeychainAPIKeyStore(service: "com.personal.SimpleLedger.tests.\(id.uuidString).\($0.rawValue)") },
                defaults: defaults, tester: Stage20OfflineConnectionTester())
        }
        #endif
        return AISettings(keyStores: { $0.keyStore() }, defaults: .standard,
                          tester: AIConnectionTester(defaults: .standard))
    }
}
