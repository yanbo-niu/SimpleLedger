import Foundation

// =====================================================================
// MARK: - AI 服务商表（2.12）
// 新增服务商：在 AIProvider 里加一个 case，再在下面 `profile` 里加一行。
// 改预设模型名：只改下面各行的 `defaultModel` / `presetModels`。
// 所有 OpenAI 兼容（Chat Completions）的服务商共用同一套请求代码；
// OpenAI 自身沿用 Responses API（严格 JSON Schema），Claude 用原生 Messages API。
// 模型名核对日期：OpenAI 2026-11-18（v2.11）；DeepSeek、Claude、通义千问 2026-11-19，
// 均按各家官方文档。
// =====================================================================

/// How requests to a provider are shaped.
enum AIRequestStyle {
    /// OpenAI Responses API with strict JSON Schema output (`/responses`).
    case openAIResponses
    /// OpenAI-compatible Chat Completions with `json_object` mode (`/chat/completions`).
    case chatCompletions
    /// Anthropic Messages API (`/messages`), JSON requested by prompt.
    case anthropicMessages
}

/// A selectable region with its own base URL (Alibaba Cloud Model Studio keys
/// are bound to one region and cannot be used in another).
struct AIRegion: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
}

/// One row of the provider table.
struct AIProviderProfile {
    let displayName: String
    let style: AIRequestStyle
    /// Fixed base URL; nil when it comes from `regions` or is typed by the user.
    let baseURL: String?
    /// Region choices (first = default); empty when not region-bound.
    let regions: [AIRegion]
    let defaultModel: String
    /// Offered in the model list (default first); "自定义模型名" is always available too.
    let presetModels: [String]
    /// True only for OpenAI's strict JSON Schema; others are validated locally
    /// and retried once when the JSON does not pass.
    let supportsStrictSchema: Bool
    /// Keychain service of this provider's API Key. Stored on devices; never rename.
    let keychainService: String
    /// UserDefaults key of the saved model. Stored on devices; never rename.
    let modelPreferenceKey: String
    /// Non-standard fields added to every Chat Completions request body.
    let extraBody: [String: Bool]
}

extension AIProvider {
    var profile: AIProviderProfile {
        switch self {
        case .openAI:
            AIProviderProfile(
                displayName: "OpenAI", style: .openAIResponses,
                baseURL: "https://api.openai.com/v1", regions: [],
                defaultModel: "gpt-6.2-sol",
                presetModels: ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-5.4"],
                supportsStrictSchema: true,
                keychainService: "com.personal.SimpleLedger.openai",
                modelPreferenceKey: "openai.supportedModelID", extraBody: [:])
        case .deepSeek:
            AIProviderProfile(
                displayName: "DeepSeek", style: .chatCompletions,
                baseURL: "https://api.deepseek.com", regions: [],
                defaultModel: "deepseek-flash",
                presetModels: ["deepseek-flash", "deepseek-v4-pro"],
                supportsStrictSchema: false,
                keychainService: "com.personal.SimpleLedger.deepseek",
                modelPreferenceKey: "ai.model.deepseek", extraBody: [:])
        case .qwen:
            // Shared DashScope domains: no workspace ID needed, officially still
            // supported alongside the newer workspace domains.
            AIProviderProfile(
                displayName: String(localized: "通义千问（阿里云百炼）"), style: .chatCompletions,
                baseURL: nil,
                regions: [
                    AIRegion(id: "singapore", name: String(localized: "新加坡"),
                             baseURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
                    AIRegion(id: "beijing", name: String(localized: "中国北京"),
                             baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
                    AIRegion(id: "hongkong", name: String(localized: "中国香港"),
                             baseURL: "https://cn-hongkong.dashscope.aliyuncs.com/compatible-mode/v1")
                ],
                defaultModel: "qwen-plus",
                presetModels: ["qwen-plus", "qwen-flash", "qwen3.8-flash", "qwen3.8-max"],
                supportsStrictSchema: false,
                keychainService: "com.personal.SimpleLedger.qwen",
                modelPreferenceKey: "ai.model.qwen",
                // Thinking off: transcription needs a quick, stable answer.
                extraBody: ["enable_thinking": false])
        case .claude:
            AIProviderProfile(
                displayName: "Claude (Anthropic)", style: .anthropicMessages,
                baseURL: "https://api.anthropic.com/v1", regions: [],
                defaultModel: "claude-opus-5-5",
                presetModels: ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-fable-5-2"],
                supportsStrictSchema: false,
                keychainService: "com.personal.SimpleLedger.anthropic",
                modelPreferenceKey: "ai.model.anthropic", extraBody: [:])
        case .custom:
            // Any OpenAI-compatible service (Kimi, GLM, Doubao…): the user
            // enters base URL, model name and key.
            AIProviderProfile(
                displayName: String(localized: "自定义（OpenAI 兼容）"), style: .chatCompletions,
                baseURL: nil, regions: [],
                defaultModel: "", presetModels: [],
                supportsStrictSchema: false,
                keychainService: "com.personal.SimpleLedger.custom",
                modelPreferenceKey: "ai.model.custom", extraBody: [:])
        }
    }
}

// MARK: - Provider identity and saved settings

/// The AI services the app can call. Raw values are stored in `ai.providerID`
/// and in background request tags; never rename them, only append.
enum AIProvider: String, CaseIterable, Identifiable {
    case openAI = "openai"
    case deepSeek = "deepseek"
    case qwen = "qwen"
    case claude = "anthropic"
    case custom = "custom"

    var id: String { rawValue }
    var displayName: String { profile.displayName }
    var defaultModel: String { profile.defaultModel }
    var keychainService: String { profile.keychainService }
    var modelPreferenceKey: String { profile.modelPreferenceKey }

    /// 2.11 name kept for callers; the list now lives in the provider table.
    static var openAIModelChoices: [String] { AIProvider.openAI.profile.presetModels }

    static let providerPreferenceKey = "ai.providerID"
    /// 2.12: saved custom base URL (not a secret).
    static let customBaseURLPreferenceKey = "ai.custom.baseURL"
    /// 2.12: saved region ID of a region-bound provider ("ai.qwen.region").
    var regionPreferenceKey: String { "ai.\(rawValue).region" }
    static let anthropicVersion = "2026-10-21"

    var connectionSuccessMessage: String {
        switch self {
        case .openAI, .claude:
            String(localized: "连接成功，已确认所选模型可访问。未发送记账内容；此测试不验证生成权限或余额额度。")
        case .deepSeek:
            String(localized: "连接成功，API Key、模型名和账户余额均可用。测试只发送了一个“ping”，未发送记账内容。")
        case .qwen, .custom:
            String(localized: "连接成功，API Key 和模型名均可用。测试只发送了一个“ping”，未发送记账内容。")
        }
    }

    /// Model names go into request bodies and, for OpenAI/Claude connection tests,
    /// a URL path. A strict character set keeps them from altering the URL, and
    /// the length/prefix limits stop a pasted API key being sent as a model name.
    /// Chat Completions providers never put the model in a URL, so names such as
    /// "moonshotai/kimi-k2" (with "/") are allowed there.
    static func isValidModelID(_ value: String, allowsSlash: Bool = false) -> Bool {
        guard (1...(allowsSlash ? 128 : 64)).contains(value.utf8.count), !value.lowercased().hasPrefix("sk-"),
              let first = value.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first), first.isASCII else { return false }
        let extra = allowsSlash ? "._:-/" : "._:-"
        return value.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || extra.unicodeScalars.contains($0))
        }
    }

    func isValidModel(_ value: String) -> Bool {
        Self.isValidModelID(value, allowsSlash: profile.style == .chatCompletions)
    }

    /// The saved provider; installs from before 2.2 have none and used OpenAI.
    static func saved(in defaults: UserDefaults = .standard) -> AIProvider {
        defaults.string(forKey: providerPreferenceKey).flatMap(AIProvider.init(rawValue:)) ?? .openAI
    }

    func savedModel(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: modelPreferenceKey).flatMap { isValidModel($0) ? $0 : nil }
    }

    /// The saved region, or the first one when none was saved.
    func savedRegion(in defaults: UserDefaults = .standard) -> AIRegion? {
        let regions = profile.regions
        let id = defaults.string(forKey: regionPreferenceKey)
        return regions.first { $0.id == id } ?? regions.first
    }

    /// Base URL actually used: fixed, from the saved region, or the saved custom
    /// URL. Nil when a custom provider has no valid URL yet.
    func baseURL(in defaults: UserDefaults = .standard) -> URL? {
        if let fixed = profile.baseURL { return URL(string: fixed) }
        if let region = savedRegion(in: defaults) { return URL(string: region.baseURL) }
        return Self.normalizedBaseURL(defaults.string(forKey: Self.customBaseURLPreferenceKey) ?? "")
    }

    /// Transaction parsing endpoint for the saved settings.
    func parsingEndpoint(in defaults: UserDefaults = .standard) -> URL? {
        baseURL(in: defaults).map { Self.parsingEndpoint(style: profile.style, baseURL: $0) }
    }

    static func parsingEndpoint(style: AIRequestStyle, baseURL: URL) -> URL {
        switch style {
        case .openAIResponses: baseURL.appendingPathComponent("responses")
        case .chatCompletions: baseURL.appendingPathComponent("chat").appendingPathComponent("completions")
        case .anthropicMessages: baseURL.appendingPathComponent("messages")
        }
    }

    /// A user-entered base URL: HTTPS only (the key travels in a header), no
    /// credentials, query or fragment. A pasted full ".../chat/completions"
    /// address is reduced to its base.
    static func normalizedBaseURL(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 256,
              !value.unicodeScalars.contains(where: { $0.properties.isWhitespace }) else { return nil }
        while value.hasSuffix("/") { value.removeLast() }
        if value.lowercased().hasSuffix("/chat/completions") { value.removeLast("/chat/completions".count) }
        while value.hasSuffix("/") { value.removeLast() }
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              let url = components.url else { return nil }
        return url
    }

    func keyStore() -> KeychainAPIKeyStore {
        KeychainAPIKeyStore(service: keychainService)
    }
}
