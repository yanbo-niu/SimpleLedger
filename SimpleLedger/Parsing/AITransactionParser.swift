import Foundation

/// Fixed messages intentionally exclude server text, credentials and memo contents.
enum ParsingError: LocalizedError, Equatable {
    case invalidInput
    case inputTooLong
    case invalidAccounts
    case missingCredentials
    case invalidCredentials
    case unsupportedModel
    case keyUnavailable
    case authenticationFailed
    case regionKeyRejected
    case missingBaseURL
    case forbidden
    case modelUnavailable
    case rateLimited
    case insufficientBalance
    case serverUnavailable
    case redirectRejected
    case invalidResponse
    case responseTooLarge
    case incompleteResponse
    case unsupportedParameter
    case refused
    case invalidCandidate
    case networkUnavailable
    case timedOut
    case cancelled
    case requestFailed
    /// 提示词 1.0: the memo names a currency the currency table does not have.
    case unsupportedCurrency

    /// Message in the current language, for the screen.
    var errorDescription: String? { String(localized: resource) }

    /// The Chinese message written to RawEntry.errorMessage; AppText.display
    /// shows it in the current language.
    var storedMessage: String { AppText.stored(resource) }

    private var resource: LocalizedStringResource {
        switch self {
        case .invalidInput: "原始记录或创建时间无效，无法解析。"
        case .inputTooLong: "该原文过长，请拆分为较短的记录后重新转录；原文未改动。"
        case .invalidAccounts: "账户配置无法安全用于解析，请检查账户后重试。"
        case .missingCredentials: "请先在设置中保存所选 AI 服务的 API Key。"
        case .invalidCredentials: "API Key 格式无效，请在设置中检查密钥。"
        case .unsupportedModel: "模型名格式无效，请在设置中检查。"
        case .keyUnavailable: "无法读取 API Key，请解锁设备后重试。"
        case .authenticationFailed: "API Key 无效或已失效，请更新后重试。"
        case .regionKeyRejected: "API Key 无效，或与所选地域不匹配（百炼的 API Key 不能跨地域使用），请在设置中检查；原文未改动。"
        case .missingBaseURL: "请先在设置中填写并保存自定义服务的 Base URL；原文未改动。"
        case .forbidden: "当前 API Key 没有访问权限，请检查服务商后台的项目权限。"
        case .modelUnavailable: "模型名不存在或没有访问权限，请在设置中检查模型名。"
        case .rateLimited: "请求过于频繁或额度不足，请检查服务商账户后稍后重试。"
        case .insufficientBalance: "AI 服务账户余额或额度不足，请充值后重试；原文未改动。"
        case .serverUnavailable: "AI 服务暂时不可用，请稍后重试。"
        case .redirectRejected: "解析地址发生跳转，已停止请求，请稍后重试。"
        case .invalidResponse: "服务返回的解析结果格式无效，原文未改动。"
        case .responseTooLarge: "解析结果过大，已停止处理；原文未改动。"
        case .incompleteResponse: "解析结果未完整返回，原文未改动，请稍后重试。"
        case .unsupportedParameter: "所选模型不支持当前请求参数，请在设置中换一个模型；原文未改动。"
        case .refused: "服务未能解析这条记录，原文未改动。"
        case .invalidCandidate: "候选内容未通过本地安全校验，原文未改动。"
        case .networkUnavailable: "无法连接网络，请检查网络后重试。"
        case .timedOut: "解析请求超时，原文未改动，请稍后重试。"
        case .cancelled: "解析已取消，原文未改动。"
        case .requestFailed: "解析请求失败，请检查网络和 AI 服务设置后重试。"
        case .unsupportedCurrency: "原文里的币种 App 暂不支持（不在币种表里），这条没有转录，原文保留；可以改写后重试，或用“按原文自己填”。"
        }
    }
}

/// Returns transient suggestions only. It owns no ModelContext, writes
/// no RawEntry status, and has no route into the approved ledger or balance engine.
/// Its caller must explicitly invoke parse; constructing this service does no I/O.
@MainActor
final class AITransactionParser {
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    private let keyStore: (any APIKeyStore)?
    private let transport: Transport
    private let defaults: UserDefaults

    /// Without an injected store, each provider reads its own Keychain item.
    /// `defaults` supplies the saved Qwen region and custom base URL.
    init(keyStore: (any APIKeyStore)? = nil, transport: Transport? = nil, defaults: UserDefaults = .standard) {
        self.keyStore = keyStore
        self.transport = transport ?? Self.defaultTransport
        self.defaults = defaults
    }

    func parse(source: RawEntrySourceSnapshot, accounts: [ParsingAccount],
               modelID: String, provider: AIProvider = .openAI,
               preferences: [PaymentPreferenceSummary] = []) async throws -> ParsedCandidateGroup {
        do {
            try Task.checkCancellation()
            try ParsingContract.validateInput(source: source, accounts: accounts)
            guard provider.isValidModel(modelID) else {
                throw ParsingError.unsupportedModel
            }
            guard let endpoint = provider.parsingEndpoint(in: defaults) else {
                throw ParsingError.missingBaseURL
            }
            // Validate input and build the non-secret body before reading Keychain.
            let body = try ParsingContract.requestBody(provider: provider, source: source, accounts: accounts,
                                                      modelID: modelID, preferences: preferences)
            let keyStore = self.keyStore ?? provider.keyStore()
            let key: String
            do {
                guard let value = try keyStore.readKey(), !value.isEmpty else {
                    throw ParsingError.missingCredentials
                }
                key = value
            } catch let error as ParsingError {
                throw error
            } catch {
                throw ParsingError.keyUnavailable
            }
            guard KeychainAPIKeyStore.isValidKey(key) else {
                throw ParsingError.invalidCredentials
            }
            // Providers other than OpenAI may think before answering, so allow longer requests.
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: provider == .openAI ? 60 : 180)
            request.httpMethod = "POST"
            if provider.profile.style == .anthropicMessages {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue(AIProvider.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            } else {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = body

            // 2.12: without strict schema the JSON may be valid but have wrong
            // fields or types. Such a result is sent once more; a second
            // failure goes to the normal failure flow (raw text kept).
            var retried = false
            while true {
                try Task.checkCancellation()
                let (data, response) = try await transport(request)
                try Task.checkCancellation()
                try Self.checkStatus(data: data, response: response, provider: provider, endpoint: endpoint)
                do {
                    return try Self.decodeContent(data, provider: provider, source: source, accounts: accounts)
                } catch let error as ParsingError where !retried && Self.retriesInvalidContent(provider)
                            && (error == .invalidResponse || error == .invalidCandidate) {
                    retried = true
                }
            }
        } catch {
            throw Self.parsingError(from: error)
        }
    }

    /// 提示词 1.0 (2026-12-06, 用户确认): every provider gets one automatic
    /// resend when its JSON does not pass the local check (2.12: only providers
    /// without strict schema). Network, timeout and server errors are not resent.
    static func retriesInvalidContent(_ provider: AIProvider) -> Bool {
        true
    }

    /// Shared by the in-process path and by results the system delivers after
    /// the app was relaunched in the background (2.7). A relaunch delivery is
    /// not resent automatically.
    static func interpret(data: Data, response: URLResponse, provider: AIProvider, endpoint: URL?,
                          source: RawEntrySourceSnapshot, accounts: [ParsingAccount]) throws -> ParsedCandidateGroup {
        try checkStatus(data: data, response: response, provider: provider, endpoint: endpoint)
        return try decodeContent(data, provider: provider, source: source, accounts: accounts)
    }

    static func checkStatus(data: Data, response: URLResponse, provider: AIProvider, endpoint: URL?) throws {
        guard let http = response as? HTTPURLResponse, let endpoint, http.url == endpoint else {
            throw ParsingError.invalidResponse
        }
        switch http.statusCode {
        case 200: break
        case 301...399: throw ParsingError.redirectRejected
        case 400, 422: throw Self.classifyRejected(data)
        case 401 where provider == .qwen: throw ParsingError.regionKeyRejected
        case 401: throw ParsingError.authenticationFailed
        case 402: throw ParsingError.insufficientBalance
        case 403: throw ParsingError.forbidden
        case 404: throw ParsingError.modelUnavailable
        case 429: throw ParsingError.rateLimited
        case 500...599: throw ParsingError.serverUnavailable
        default: throw ParsingError.invalidResponse
        }
        guard data.count <= ParsingContract.maximumResponseBytes else {
            throw ParsingError.responseTooLarge
        }
    }

    static func decodeContent(_ data: Data, provider: AIProvider, source: RawEntrySourceSnapshot,
                              accounts: [ParsingAccount]) throws -> ParsedCandidateGroup {
        let content: Data
        switch provider.profile.style {
        case .openAIResponses: content = try Self.structuredContent(from: data)
        case .chatCompletions: content = try LenientCandidateJSON.normalize(Self.chatCompletionText(from: data))
        case .anthropicMessages: content = try LenientCandidateJSON.normalize(Self.claudeMessageText(from: data))
        }
        // 3.0: a live response must carry the currency fields; a model that
        // drops them gets the usual one resend, never a silent SGD.
        return try ParsingCandidateValidator.decode(content, source: source, accounts: accounts,
                                                    requiresCurrency: true)
    }

    static func parsingError(from error: Error) -> ParsingError {
        switch error {
        case let error as ParsingError: return error
        case is CancellationError: return .cancelled
        case let error as URLError:
            switch error.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed:
                return .networkUnavailable
            default: return .requestFailed
            }
        default: return .requestFailed
        }
    }

    /// Error bodies are only matched against a few fixed phrases and never shown,
    /// because they may echo credentials or memo text.
    static func classifyRejected(_ data: Data) -> ParsingError {
        let text = String(decoding: data.prefix(16_384), as: UTF8.self).lowercased()
        if text.contains("credit balance") || text.contains("insufficient balance")
            || text.contains("insufficient_quota") || text.contains("arrearage")
            || text.contains("good standing") {
            return .insufficientBalance
        }
        if text.contains("unsupported_parameter") || text.contains("unsupported_value")
            || text.contains("unsupported parameter") || text.contains("unsupported value")
            || text.contains("enable_thinking") {
            return .unsupportedParameter
        }
        if text.contains("model not exist") || text.contains("model_not_found")
            || text.contains("does not exist") || text.contains("invalid model") {
            return .modelUnavailable
        }
        return .invalidResponse
    }

    /// Chat Completions (DeepSeek, Qwen, custom): `choices[0].message.content`. In JSON mode an
    /// invalid result comes back as blank content.
    static func chatCompletionText(from data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]], let choice = choices.first,
              let message = choice["message"] as? [String: Any] else {
            throw ParsingError.invalidResponse
        }
        switch choice["finish_reason"] as? String {
        case "stop": break
        case "length": throw ParsingError.incompleteResponse
        case "content_filter": throw ParsingError.refused
        default: throw ParsingError.invalidResponse
        }
        guard let text = message["content"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParsingError.invalidResponse
        }
        return text
    }

    /// Claude Messages API: concatenated `text` blocks; thinking blocks are skipped.
    static func claudeMessageText(from data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["type"] as? String == "message",
              let content = root["content"] as? [[String: Any]] else {
            throw ParsingError.invalidResponse
        }
        switch root["stop_reason"] as? String {
        case "end_turn", "stop_sequence": break
        case "max_tokens": throw ParsingError.incompleteResponse
        case "refusal": throw ParsingError.refused
        default: throw ParsingError.invalidResponse
        }
        let text = content.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParsingError.invalidResponse
        }
        return text
    }

    /// The API envelope may contain metadata added by the server. Candidate JSON
    /// itself is checked by the strict local schema validator, not this extractor.
    private static func structuredContent(from data: Data) throws -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["object"] as? String == "response",
              let status = root["status"] as? String else {
            throw ParsingError.invalidResponse
        }
        if status == "incomplete" { throw ParsingError.incompleteResponse }
        guard status == "completed",
              root["error"] == nil || root["error"] is NSNull,
              root["incomplete_details"] == nil || root["incomplete_details"] is NSNull,
              let output = root["output"] as? [[String: Any]] else {
            throw ParsingError.invalidResponse
        }
        var messages: [[String: Any]] = []
        for item in output {
            switch item["type"] as? String {
            case "reasoning": continue
            case "message": messages.append(item)
            default: throw ParsingError.invalidResponse
            }
        }
        guard messages.count == 1, let message = messages.first,
              message["role"] as? String == "assistant",
              let content = message["content"] as? [[String: Any]] else {
            throw ParsingError.invalidResponse
        }
        if content.contains(where: { $0["type"] as? String == "refusal" }) {
            throw ParsingError.refused
        }
        guard message["status"] as? String == "completed" else {
            throw ParsingError.incompleteResponse
        }
        guard content.count == 1, let part = content.first,
              part["type"] as? String == "output_text",
              let text = part["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParsingError.invalidResponse
        }
        return Data(text.utf8)
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 90
        configuration.waitsForConnectivity = false
        return configuration
    }

    /// 2.7: a transcription request goes through the system background session,
    /// so leaving the app or locking the screen does not stop it.
    private static func defaultTransport(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if let tag = BackgroundTranscriptionTag.current, BackgroundTranscriptionSession.shared.isActive {
            return try await BackgroundTranscriptionSession.shared.send(request, tag: tag)
        }
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let configuration = sessionConfiguration()
        if request.timeoutInterval > configuration.timeoutIntervalForRequest {
            configuration.timeoutIntervalForRequest = request.timeoutInterval
            configuration.timeoutIntervalForResource = request.timeoutInterval + 60
        }
        let session = URLSession(configuration: configuration,
                                 delegate: AIRedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        // Rejected requests keep only a small body for local classification;
        // it might echo credentials or raw text, so it is never displayed.
        if status == 400 || status == 422 {
            var data = Data()
            for try await byte in bytes {
                guard data.count < 16_384 else { break }
                data.append(byte)
            }
            return (data, response)
        }
        guard status == 200 else { return (Data(), response) }
        guard response.expectedContentLength <= Int64(ParsingContract.maximumResponseBytes) else {
            throw ParsingError.responseTooLarge
        }
        return (try await boundedData(from: bytes), response)
    }

    /// Enforce the limit while receiving, including absent or false Content-Length.
    /// The session is cancelled by send's defer when this throws.
    static func boundedData<Bytes: AsyncSequence>(from bytes: Bytes) async throws -> Data
        where Bytes.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < ParsingContract.maximumResponseBytes else {
                throw ParsingError.responseTooLarge
            }
            data.append(byte)
        }
        return data
    }
}
