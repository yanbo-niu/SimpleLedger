import Foundation

@MainActor
protocol OpenAIConnectionTesting {
    func testConnection(apiKey: String, modelID: String) async throws
}

enum OpenAIConnectionError: LocalizedError, Equatable {
    case missingCredentials
    case invalidCredentials
    case unsupportedModel
    case authenticationFailed
    case forbidden
    case modelUnavailable
    case rateLimited
    case serverUnavailable
    case redirectRejected
    case invalidResponse
    case networkUnavailable
    case timedOut
    case cancelled
    case connectionFailed

    var errorDescription: String? {
        switch self {
        case .missingCredentials: "请先输入并保存 OpenAI API Key。"
        case .invalidCredentials: "API Key 格式无效，请检查是否包含空格、换行或其他无效字符。"
        case .unsupportedModel: "请选择受支持的模型后重试。"
        case .authenticationFailed: "API Key 无效或已失效，请更新后重试。"
        case .forbidden: "当前 API Key 没有访问权限，请检查 OpenAI 项目权限。"
        case .modelUnavailable: "当前模型不可用或没有访问权限，请检查模型和 OpenAI 项目。"
        case .rateLimited: "请求受限或额度不足，请检查 OpenAI 账户后稍后重试。"
        case .serverUnavailable: "OpenAI 服务暂时不可用，请稍后重试。"
        case .redirectRejected: "连接地址发生跳转，已停止测试，请稍后重试。"
        case .invalidResponse: "服务返回了无法确认的结果，请稍后重试。"
        case .networkUnavailable: "无法连接网络，请检查网络连接后重试。"
        case .timedOut: "连接超时，请检查网络后重试。"
        case .cancelled: "连接测试已取消。"
        case .connectionFailed: "连接测试失败，请检查网络与 OpenAI 配置后重试。"
        }
    }
}

/// A metadata-only request: no generation, saved text, account data or database access.
/// Keep transport errors and response bodies out of user messages and logs because
/// an upstream service can echo request credentials in either one.
@MainActor
final class OpenAIConnectionTester: OpenAIConnectionTesting {
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)
    private let transport: Transport

    init(transport: Transport? = nil) {
        self.transport = transport ?? Self.send
    }

    func testConnection(apiKey: String, modelID: String) async throws {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenAIConnectionError.missingCredentials
        }
        // Do not require a particular key prefix; reject header injection and
        // unreasonable input without including any part of the value in errors.
        guard KeychainAPIKeyStore.isValidKey(apiKey) else {
            throw OpenAIConnectionError.invalidCredentials
        }
        // A model entered in the wrong field must never become part of a URL.
        guard SupportedOpenAIModel(rawValue: modelID) != nil else {
            throw OpenAIConnectionError.unsupportedModel
        }
        let url = URL(string: "https://api.openai.com/v1/models/\(modelID)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            try Task.checkCancellation()
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url == url else {
                throw OpenAIConnectionError.invalidResponse
            }
            switch http.statusCode {
            case 200: break
            case 301...399: throw OpenAIConnectionError.redirectRejected
            case 401: throw OpenAIConnectionError.authenticationFailed
            case 403: throw OpenAIConnectionError.forbidden
            case 404: throw OpenAIConnectionError.modelUnavailable
            case 429: throw OpenAIConnectionError.rateLimited
            case 500...599: throw OpenAIConnectionError.serverUnavailable
            default: throw OpenAIConnectionError.invalidResponse
            }
            guard let model = try? JSONDecoder().decode(ModelMetadata.self, from: data),
                  model.object == "model", model.id == modelID else {
                throw OpenAIConnectionError.invalidResponse
            }
        } catch let error as OpenAIConnectionError {
            throw error
        } catch is CancellationError {
            throw OpenAIConnectionError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw OpenAIConnectionError.cancelled
            case .timedOut: throw OpenAIConnectionError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed:
                throw OpenAIConnectionError.networkUnavailable
            default: throw OpenAIConnectionError.connectionFailed
            }
        } catch {
            throw OpenAIConnectionError.connectionFailed
        }
    }

    private struct ModelMetadata: Decodable {
        let id: String
        let object: String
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
                                 delegate: OpenAIRedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await session.data(for: request)
    }
}

/// Reject even same-origin redirects; credentials stay on the exact chosen URL.
final class OpenAIRedirectBlocker: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
