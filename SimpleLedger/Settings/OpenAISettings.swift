import Foundation
import Observation

/// Explicitly supported IDs prevent arbitrary input (including a misplaced key)
/// from being persisted as a preference or sent in a request URL.
enum SupportedOpenAIModel: String, CaseIterable, Identifiable {
    case mini = "gpt-5.4-mini"
    case standard = "gpt-5.4"

    var id: String { rawValue }
}

@MainActor
@Observable
final class OpenAISettings {
    var keyInput = "" {
        didSet { message = nil }
    }
    var selectedModel: SupportedOpenAIModel {
        didSet { message = nil }
    }
    private(set) var hasSavedKey = false
    private(set) var isTesting = false
    private(set) var message: String?
    private(set) var messageIsError = false
    private(set) var savedModel: SupportedOpenAIModel?

    static let modelPreferenceKey = "openai.supportedModelID"
    private let keyStore: any APIKeyStore
    private let defaults: UserDefaults
    private let tester: any OpenAIConnectionTesting
    private var testTask: Task<Void, Never>?
    private var testID: UUID?

    init(keyStore: any APIKeyStore, defaults: UserDefaults,
         tester: any OpenAIConnectionTesting) {
        self.keyStore = keyStore
        self.defaults = defaults
        self.tester = tester
        let model = defaults.string(forKey: Self.modelPreferenceKey)
            .flatMap(SupportedOpenAIModel.init(rawValue:))
        selectedModel = model ?? .mini
        savedModel = model
        // Never display an unvalidated preference string, or load a stored key
        // into a text field. Reading the page performs no network request.
        refreshKeyStatus()
    }

    var hasUnsavedChanges: Bool {
        !keyInput.isEmpty || selectedModel != savedModel
    }

    func refreshKeyStatus() {
        do {
            hasSavedKey = try keyStore.containsKey()
        } catch {
            hasSavedKey = false
            show("无法读取安全存储，请解锁设备后重试。", isError: true)
        }
    }

    func save() {
        guard !isTesting else { return }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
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
            // Only the typed allowlisted model ID enters ordinary preferences.
            defaults.set(selectedModel.rawValue, forKey: Self.modelPreferenceKey)
            savedModel = selectedModel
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
        guard !hasUnsavedChanges, let savedModel else {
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
                try await tester.testConnection(apiKey: key, modelID: savedModel.rawValue)
                guard !Task.isCancelled, let self, self.testID == id else { return }
                self.show("连接成功，已确认所选模型可访问。未发送记账内容；此测试不验证生成权限或余额额度。", isError: false)
            } catch {
                guard !Task.isCancelled, let self, self.testID == id else { return }
                // Never surface arbitrary errors: they may contain headers or
                // an API response echoing a credential.
                self.show((error as? OpenAIConnectionError)?.errorDescription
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
    }

    private func show(_ text: String, isError: Bool) {
        messageIsError = isError
        message = text
    }

    static func live() -> OpenAISettings {
        #if DEBUG
        // UI tests get their own Keychain namespace and preferences. An
        // injected offline tester prevents accidental real network requests.
        if ProcessInfo.processInfo.arguments.contains("-stage20-settings-test"),
           ProcessInfo.processInfo.arguments.contains("-stage07-empty-ledger-test"),
           let value = ProcessInfo.processInfo.environment["STAGE20_SETTINGS_ID"],
           let id = UUID(uuidString: value),
           let defaults = UserDefaults(suiteName: "Stage20.\(id.uuidString)") {
            return OpenAISettings(
                keyStore: KeychainAPIKeyStore(service: "com.personal.SimpleLedger.tests.\(id.uuidString)"),
                defaults: defaults, tester: Stage20OfflineConnectionTester())
        }
        #endif
        return OpenAISettings(keyStore: KeychainAPIKeyStore(), defaults: .standard,
                              tester: OpenAIConnectionTester())
    }
}

#if DEBUG
private struct Stage20OfflineConnectionTester: OpenAIConnectionTesting {
    func testConnection(apiKey: String, modelID: String) async throws {
        throw OpenAIConnectionError.networkUnavailable
    }
}
#endif
