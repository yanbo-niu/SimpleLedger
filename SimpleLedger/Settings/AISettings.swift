import Foundation
import Observation

/// Settings for the chosen AI provider: provider, editable model name and a
/// per-provider Keychain key. Pre-2.2 installs (no provider saved) resolve to
/// OpenAI with their original Keychain item and model preference.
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
            modelInput = selectedProvider.savedModel(in: defaults) ?? selectedProvider.defaultModel
            refreshKeyStatus()
        }
    }
    var modelInput: String {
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
        // Never load a stored key into a text field. Reading the page performs
        // no network request.
        refreshKeyStatus()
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
    }

    func refreshKeyStatus() {
        do {
            hasSavedKey = try keyStore.containsKey()
        } catch {
            hasSavedKey = false
            show("无法读取钥匙串，请解锁设备后重试。", isError: true)
        }
    }

    /// 2.11: OpenAI models for the settings list; empty for providers whose
    /// model is typed in. A current model outside the list stays selectable.
    var modelChoices: [String] {
        guard selectedProvider == .openAI else { return [] }
        let choices = AIProvider.openAIModelChoices
        return choices.contains(trimmedModel) || trimmedModel.isEmpty ? choices : choices + [trimmedModel]
    }

    func resetModelToDefault() {
        modelInput = selectedProvider.defaultModel
    }

    func save() {
        guard !isTesting else { return }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = trimmedModel
        guard AIProvider.isValidModelID(model) else {
            show("模型名格式无效，只能包含英文字母、数字和 . _ : -，且不能是 API Key。", isError: true)
            return
        }
        do {
            if !keyInput.isEmpty {
                guard KeychainAPIKeyStore.isValidKey(key) else {
                    show("API Key 格式无效，请粘贴完整密钥，勿包含空格或换行。", isError: true)
                    return
                }
                try keyStore.saveKey(key)
                hasSavedKey = true
            } else {
                hasSavedKey = try keyStore.containsKey()
                guard hasSavedKey else {
                    show("请先输入 API Key。", isError: true)
                    return
                }
            }
            // Only the provider ID and validated model name enter ordinary preferences.
            defaults.set(model, forKey: selectedProvider.modelPreferenceKey)
            defaults.set(selectedProvider.rawValue, forKey: AIProvider.providerPreferenceKey)
            savedProvider = selectedProvider
            modelInput = model
            keyInput = ""
            show("设置已保存到本机，尚未测试连接。", isError: false)
        } catch {
            show("保存失败，输入已保留，请解锁设备后重试。", isError: true)
        }
    }

    func removeKey() {
        guard !isTesting else { return }
        do {
            try keyStore.deleteKey()
            hasSavedKey = false
            keyInput = ""
            show("API Key 已从本机移除。", isError: false)
        } catch {
            show("未能移除 API Key，请解锁设备后重试。", isError: true)
        }
    }

    func testConnection() {
        guard !isTesting else { return }
        message = nil
        guard hasSavedKey else {
            show("请先输入并保存 API Key。", isError: true)
            return
        }
        guard !hasUnsavedChanges, let provider = savedProvider,
              let model = provider.savedModel(in: defaults) else {
            show("请先保存设置，再测试连接。", isError: true)
            return
        }
        let key: String
        do {
            guard let storedKey = try keyStore.readKey(), !storedKey.isEmpty else {
                hasSavedKey = false
                show("请先输入并保存 API Key。", isError: true)
                return
            }
            key = storedKey
        } catch {
            show("无法读取 API Key，请解锁设备后重试。", isError: true)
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
                          ?? "连接失败，请稍后重试。", isError: true)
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
            show("已取消连接测试。", isError: false)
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
                              tester: AIConnectionTester())
    }
}
