import Foundation

/// The AI services the app can call. Endpoints are fixed per provider (checked
/// against each vendor's official docs, 2026-11-13); only the model name is
/// user-editable. OpenAI keeps its original Keychain item and model preference
/// key so existing installs need no reconfiguration.
enum AIProvider: String, CaseIterable, Identifiable {
    case openAI = "openai"
    case deepSeek = "deepseek"
    case claude = "anthropic"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .deepSeek: "DeepSeek"
        case .claude: "Claude (Anthropic)"
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: "gpt-6.2-sol"
        case .deepSeek: "deepseek-flash"
        case .claude: "claude-opus-5-5"
        }
    }

    /// 2.11: OpenAI models offered in settings, default first. Checked against
    /// OpenAI's model page (2026-11-18). A saved model outside this list (for
    /// example gpt-5.4-mini from before 2.11) is kept and still offered.
    static let openAIModelChoices = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-5.4"]

    /// Transaction parsing endpoint.
    var parsingEndpoint: URL {
        switch self {
        case .openAI: URL(string: "https://api.openai.com/v1/responses")!
        case .deepSeek: URL(string: "https://api.deepseek.com/chat/completions")!
        case .claude: URL(string: "https://api.anthropic.com/v1/messages")!
        }
    }

    var keychainService: String {
        switch self {
        case .openAI: "com.personal.SimpleLedger.openai"
        case .deepSeek: "com.personal.SimpleLedger.deepseek"
        case .claude: "com.personal.SimpleLedger.anthropic"
        }
    }

    /// OpenAI keeps the pre-2.2 key, so an upgraded install reads its saved model.
    var modelPreferenceKey: String {
        switch self {
        case .openAI: "openai.supportedModelID"
        case .deepSeek: "ai.model.deepseek"
        case .claude: "ai.model.anthropic"
        }
    }

    var connectionSuccessMessage: String {
        switch self {
        case .openAI, .claude:
            "连接成功，已确认所选模型可访问。未发送记账内容；此测试不验证生成权限或余额额度。"
        case .deepSeek:
            "连接成功，API Key、模型名和账户余额均可用。测试只发送了一个“ping”，未发送记账内容。"
        }
    }

    static let providerPreferenceKey = "ai.providerID"
    static let anthropicVersion = "2026-10-21"

    /// Model names go into request bodies and, for OpenAI/Claude connection tests,
    /// a URL path. A strict character set keeps them from altering the URL, and
    /// the length/prefix limits stop a pasted API key being sent as a model name.
    static func isValidModelID(_ value: String) -> Bool {
        guard (1...64).contains(value.utf8.count), !value.lowercased().hasPrefix("sk-"),
              let first = value.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first), first.isASCII else { return false }
        return value.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._:-".unicodeScalars.contains($0))
        }
    }

    /// The saved provider; installs from before 2.2 have none and used OpenAI.
    static func saved(in defaults: UserDefaults = .standard) -> AIProvider {
        defaults.string(forKey: providerPreferenceKey).flatMap(AIProvider.init(rawValue:)) ?? .openAI
    }

    func savedModel(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: modelPreferenceKey).flatMap { Self.isValidModelID($0) ? $0 : nil }
    }

    func keyStore() -> KeychainAPIKeyStore {
        KeychainAPIKeyStore(service: keychainService)
    }
}
