import Foundation

@MainActor
protocol AIConnectionTesting {
    func testConnection(apiKey: String, modelID: String, provider: AIProvider) async throws
}

enum AIConnectionError: LocalizedError, Equatable {
    case missingCredentials
    case invalidCredentials
    case unsupportedModel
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
    case networkUnavailable
    case timedOut
    case cancelled
    case connectionFailed

    var errorDescription: String? {
        switch self {
        case .missingCredentials: String(localized: "请先输入并保存 API Key。")
        case .invalidCredentials: String(localized: "API Key 格式无效，请检查是否包含空格、换行或其他无效字符。")
        case .unsupportedModel: String(localized: "模型名格式无效，请检查后重试。")
        case .authenticationFailed: String(localized: "API Key 无效或已失效，请更新后重试。")
        case .regionKeyRejected: String(localized: "API Key 无效，或与所选地域不匹配（百炼的 API Key 不能跨地域使用），请检查地域和 API Key。")
        case .missingBaseURL: String(localized: "请先填写并保存有效的 Base URL（以 https:// 开头）。")
        case .forbidden: String(localized: "当前 API Key 没有访问权限，请检查服务商后台的项目权限。")
        case .modelUnavailable: String(localized: "模型名不存在或没有访问权限，请检查模型名是否拼写正确。")
        case .rateLimited: String(localized: "请求过于频繁或额度不足，请检查服务商账户后稍后重试。")
        case .insufficientBalance: String(localized: "账户余额或额度不足，请到服务商后台充值后再试。")
        case .serverUnavailable: String(localized: "AI 服务暂时不可用，请稍后重试。")
        case .redirectRejected: String(localized: "连接地址发生跳转，已停止测试，请稍后重试。")
        case .invalidResponse: String(localized: "服务返回了无法确认的结果，请稍后重试。")
        case .networkUnavailable: String(localized: "无法连接网络，请检查网络连接后重试。")
        case .timedOut: String(localized: "连接超时，请检查网络后重试。")
        case .cancelled: String(localized: "连接测试已取消。")
        case .connectionFailed: String(localized: "连接测试失败，请检查网络与 AI 服务设置后重试。")
        }
    }
}

/// A metadata-only request: no generation, saved text, account data or database access.
/// Keep transport errors and response bodies out of user messages and logs because
/// an upstream service can echo request credentials in either one.
@MainActor
final class AIConnectionTester: AIConnectionTesting {
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)
    private let transport: Transport
    private let defaults: UserDefaults

    /// `defaults` supplies the saved Qwen region and custom base URL.
    init(transport: Transport? = nil, defaults: UserDefaults = .standard) {
        self.transport = transport ?? Self.send
        self.defaults = defaults
    }

    func testConnection(apiKey: String, modelID: String) async throws {
        try await testConnection(apiKey: apiKey, modelID: modelID, provider: .openAI)
    }

    /// OpenAI and Claude: free model-metadata lookup (checks key and model name,
    /// not balance). Chat Completions providers (DeepSeek, Qwen, custom) have no
    /// common single-model endpoint, so they send a one-token "ping" generation,
    /// which also reveals an exhausted balance.
    func testConnection(apiKey: String, modelID: String, provider: AIProvider) async throws {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIConnectionError.missingCredentials
        }
        // Do not require a particular key prefix; reject header injection and
        // unreasonable input without including any part of the value in errors.
        guard KeychainAPIKeyStore.isValidKey(apiKey) else {
            throw AIConnectionError.invalidCredentials
        }
        // A model entered in the wrong field must never become part of a URL.
        guard provider.isValidModel(modelID) else {
            throw AIConnectionError.unsupportedModel
        }
        guard let baseURL = provider.baseURL(in: defaults) else {
            throw AIConnectionError.missingBaseURL
        }
        let request = Self.request(apiKey: apiKey, modelID: modelID, provider: provider, baseURL: baseURL)
        let url = request.url!
        let isPing = provider.profile.style == .chatCompletions

        do {
            try Task.checkCancellation()
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url == url else {
                throw AIConnectionError.invalidResponse
            }
            switch http.statusCode {
            case 200: break
            case 301...399: throw AIConnectionError.redirectRejected
            // The ping is fixed apart from the model, so a rejected request
            // usually means the model name is wrong; a few fixed phrases tell
            // balance problems apart. The body is never shown.
            case 400 where isPing, 422 where isPing:
                throw AITransactionParser.classifyRejected(data) == .insufficientBalance
                    ? AIConnectionError.insufficientBalance : AIConnectionError.modelUnavailable
            case 401 where provider == .qwen: throw AIConnectionError.regionKeyRejected
            case 401: throw AIConnectionError.authenticationFailed
            case 402: throw AIConnectionError.insufficientBalance
            case 403: throw AIConnectionError.forbidden
            case 404: throw AIConnectionError.modelUnavailable
            case 429: throw AIConnectionError.rateLimited
            case 500...599: throw AIConnectionError.serverUnavailable
            default: throw AIConnectionError.invalidResponse
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AIConnectionError.invalidResponse
            }
            let valid: Bool
            switch provider.profile.style {
            case .openAIResponses: valid = root["object"] as? String == "model" && root["id"] as? String == modelID
            case .anthropicMessages: valid = root["type"] as? String == "model" && root["id"] is String
            // Some compatible services omit "object"; a choices list is enough.
            case .chatCompletions: valid = root["object"] as? String == "chat.completion" || root["choices"] is [Any]
            }
            guard valid else { throw AIConnectionError.invalidResponse }
        } catch let error as AIConnectionError {
            throw error
        } catch is CancellationError {
            throw AIConnectionError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw AIConnectionError.cancelled
            case .timedOut: throw AIConnectionError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed:
                throw AIConnectionError.networkUnavailable
            default: throw AIConnectionError.connectionFailed
            }
        } catch {
            throw AIConnectionError.connectionFailed
        }
    }

    private static func request(apiKey: String, modelID: String, provider: AIProvider,
                                baseURL: URL) -> URLRequest {
        let style = provider.profile.style
        let url = style == .chatCompletions
            ? AIProvider.parsingEndpoint(style: style, baseURL: baseURL)
            : URL(string: baseURL.absoluteString + "/models/" + modelID)!  // model ID is validated: URL-safe
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch style {
        case .openAIResponses:
            request.httpMethod = "GET"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .anthropicMessages:
            request.httpMethod = "GET"
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue(AIProvider.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        case .chatCompletions:
            request.httpMethod = "POST"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["model": modelID, "max_tokens": 1, "stream": false,
                                       "messages": [["role": "user", "content": "ping"]]]
            for (key, value) in provider.profile.extraBody { body[key] = value }
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        return configuration
    }

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: sessionConfiguration(),
                                 delegate: AIRedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await session.data(for: request)
    }
}

/// Reject even same-origin redirects; credentials stay on the exact chosen URL.
final class AIRedirectBlocker: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
