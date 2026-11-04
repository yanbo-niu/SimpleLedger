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
    case forbidden
    case modelUnavailable
    case rateLimited
    case serverUnavailable
    case redirectRejected
    case invalidResponse
    case responseTooLarge
    case incompleteResponse
    case refused
    case invalidCandidate
    case networkUnavailable
    case timedOut
    case cancelled
    case requestFailed

    var errorDescription: String? {
        switch self {
        case .invalidInput: "原始记录或创建时间无效，无法解析。"
        case .inputTooLong: "这条记录过长，请分成较短的记录后再主动转录；原文未被改动。"
        case .invalidAccounts: "账户配置无法安全用于解析，请检查账户后重试。"
        case .missingCredentials: "请先在设置中保存 OpenAI API Key。"
        case .invalidCredentials: "API Key 格式无效，请在设置中检查密钥。"
        case .unsupportedModel: "请选择受支持的模型后重试。"
        case .keyUnavailable: "无法读取 API Key，请解锁设备后重试。"
        case .authenticationFailed: "API Key 无效或已失效，请更新后重试。"
        case .forbidden: "当前 API Key 没有访问权限，请检查 OpenAI 项目权限。"
        case .modelUnavailable: "当前模型不可用或没有访问权限，请检查模型设置。"
        case .rateLimited: "请求受限或额度不足，请检查 OpenAI 账户后稍后重试。"
        case .serverUnavailable: "OpenAI 服务暂时不可用，请稍后主动重试。"
        case .redirectRejected: "解析地址发生跳转，已停止请求，请稍后重试。"
        case .invalidResponse: "服务返回的解析结果格式无效，原文未被改动。"
        case .responseTooLarge: "解析结果过大，已停止处理；原文未被改动。"
        case .incompleteResponse: "解析结果未完整返回，原文未被改动，请稍后主动重试。"
        case .refused: "服务未能解析这条记录，原文未被改动。"
        case .invalidCandidate: "候选内容未通过本地安全校验，原文未被改动。"
        case .networkUnavailable: "无法连接网络，请检查网络后主动重试。"
        case .timedOut: "解析请求超时，原文未被改动，请稍后主动重试。"
        case .cancelled: "解析已取消，原文未被改动。"
        case .requestFailed: "解析请求失败，请检查网络和 OpenAI 配置后重试。"
        }
    }
}

/// Stage 21 returns transient suggestions only. It owns no ModelContext, writes
/// no RawEntry status, and has no route into the approved ledger or balance engine.
/// Its caller must explicitly invoke parse; constructing this service does no I/O.
@MainActor
final class OpenAITransactionParser {
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    private let keyStore: any APIKeyStore
    private let transport: Transport
    private static let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    init(keyStore: (any APIKeyStore)? = nil, transport: Transport? = nil) {
        self.keyStore = keyStore ?? KeychainAPIKeyStore()
        self.transport = transport ?? Self.send
    }

    func parse(source: RawEntrySourceSnapshot, accounts: [ParsingAccount],
               modelID: String, preferences: [PaymentPreferenceSummary] = []) async throws -> ParsedCandidateGroup {
        do {
            try Task.checkCancellation()
            try ParsingContract.validateInput(source: source, accounts: accounts)
            guard SupportedOpenAIModel(rawValue: modelID) != nil else {
                throw ParsingError.unsupportedModel
            }
            // Validate input and build the non-secret body before reading Keychain.
            let body = try ParsingContract.requestBody(source: source, accounts: accounts, modelID: modelID,
                                                      preferences: preferences)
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
            var request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: 60)
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = body

            try Task.checkCancellation()
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url == Self.endpoint else {
                throw ParsingError.invalidResponse
            }
            switch http.statusCode {
            case 200: break
            case 301...399: throw ParsingError.redirectRejected
            case 401: throw ParsingError.authenticationFailed
            case 403: throw ParsingError.forbidden
            case 404: throw ParsingError.modelUnavailable
            case 429: throw ParsingError.rateLimited
            case 500...599: throw ParsingError.serverUnavailable
            default: throw ParsingError.invalidResponse
            }
            guard data.count <= ParsingContract.maximumResponseBytes else {
                throw ParsingError.responseTooLarge
            }
            let content = try Self.structuredContent(from: data)
            return try ParsingCandidateValidator.decode(content, source: source, accounts: accounts)
        } catch let error as ParsingError {
            throw error
        } catch is CancellationError {
            throw ParsingError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw ParsingError.cancelled
            case .timedOut: throw ParsingError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed:
                throw ParsingError.networkUnavailable
            default: throw ParsingError.requestFailed
            }
        } catch {
            throw ParsingError.requestFailed
        }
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

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: sessionConfiguration(),
                                 delegate: OpenAIRedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        // Error bodies are unnecessary and might echo credentials or raw text.
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return (Data(), response) }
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
