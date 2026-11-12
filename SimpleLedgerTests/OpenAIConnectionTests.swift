import Foundation
import Testing
@testable import SimpleLedger

@MainActor
struct OpenAIConnectionTests {
    // Deliberately not a real credential. Tests never perform network requests.
    private let testCredential = UUID().uuidString + UUID().uuidString
    private let modelID = "gpt-5.4-mini"

    private func response(_ request: URLRequest, status: Int = 200,
                          body: String? = nil) -> (Data, URLResponse) {
        let json = body ?? "{\"object\":\"model\",\"id\":\"\(modelID)\"}"
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status,
                                                httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func assertFailure(_ expected: OpenAIConnectionError,
                               tester: OpenAIConnectionTester,
                               key: String? = nil, model: String? = nil) async {
        do {
            try await tester.testConnection(apiKey: key ?? testCredential, modelID: model ?? modelID)
            Issue.record("预期连接测试失败，但操作返回成功。")
        } catch {
            #expect(error as? OpenAIConnectionError == expected)
            #expect(!error.localizedDescription.contains(testCredential))
        }
    }

    @Test func connectionRequestOnlySendsAuthorizationToSelectedModelMetadataEndpoint() async throws {
        var requests: [URLRequest] = []
        let tester = OpenAIConnectionTester { request in
            requests.append(request)
            return response(request)
        }
        try await tester.testConnection(apiKey: testCredential, modelID: modelID)
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/models/gpt-5.4-mini")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.httpBodyStream == nil)
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(testCredential)")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(Set(request.allHTTPHeaderFields?.keys.map { $0.lowercased() } ?? []) == ["authorization", "accept"])
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(request.timeoutInterval == 20)
    }

    @Test func bothSupportedModelIDsCanBeTestedWithoutGeneratingContent() async throws {
        for selected in ["gpt-5.4-mini", "gpt-5.4"] {
            let tester = OpenAIConnectionTester { request in
                #expect(request.url?.lastPathComponent == selected)
                return response(request, body: "{\"object\":\"model\",\"id\":\"\(selected)\"}")
            }
            try await tester.testConnection(apiKey: testCredential, modelID: selected)
        }
    }

    @Test func missingCredentialsAndUnsafeHeaderCharactersNeverReachTransport() async {
        var requests = 0
        let tester = OpenAIConnectionTester { request in
            requests += 1
            return response(request)
        }
        for key in ["", " ", "\n\r\t", "　"] {
            await assertFailure(.missingCredentials, tester: tester, key: key)
        }
        for key in ["has space", "line\r\nAuthorization: value", "value\t", "中文", "value\u{007F}",
                    "value\u{0000}", String(repeating: "a", count: 1025)] {
            await assertFailure(.invalidCredentials, tester: tester, key: key)
        }
        #expect(requests == 0)
    }

    @Test func unsupportedOrMisplacedCredentialModelNeverBecomesURL() async {
        var requests = 0
        let tester = OpenAIConnectionTester { request in
            requests += 1
            return response(request)
        }
        for selected in ["", "sk-misplaced", "gpt-5.4-mini/../../responses", "gpt-5.4-mini?key=value",
                         "https://example.invalid", testCredential, " gpt-5.4-mini"] {
            await assertFailure(.unsupportedModel, tester: tester, model: selected)
        }
        #expect(requests == 0)
    }

    @Test func successfulStatusRequiresMatchingModelIdentityAndObject() async {
        for body in ["{}", "null", "[]", "not json", "{\"id\":\"gpt-5.4-mini\"}",
                     "{\"object\":\"model\",\"id\":\"different-model\"}",
                     "{\"object\":\"response\",\"id\":\"gpt-5.4-mini\"}"] {
            let tester = OpenAIConnectionTester { request in response(request, body: body) }
            await assertFailure(.invalidResponse, tester: tester)
        }
        let wrongStatus = OpenAIConnectionTester { request in response(request, status: 201) }
        await assertFailure(.invalidResponse, tester: wrongStatus)
    }

    @Test func rejectsNonHTTPAndUnexpectedResponseURLs() async {
        let nonHTTP = OpenAIConnectionTester { request in
            (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0,
                                 textEncodingName: nil))
        }
        await assertFailure(.invalidResponse, tester: nonHTTP)
        let wrongURL = OpenAIConnectionTester { _ in
            (Data("{\"object\":\"model\",\"id\":\"gpt-5.4-mini\"}".utf8),
             HTTPURLResponse(url: URL(string: "https://example.invalid/")!, statusCode: 200,
                             httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        await assertFailure(.invalidResponse, tester: wrongURL)
    }

    @Test func HTTPFailuresUseFixedChineseMessagesAndNeverEchoResponseBodiesOrRetry() async {
        let cases: [(Int, OpenAIConnectionError)] = [
            (400, .invalidResponse), (401, .authenticationFailed), (403, .forbidden),
            (404, .modelUnavailable), (429, .rateLimited), (500, .serverUnavailable),
            (503, .serverUnavailable), (302, .redirectRejected), (307, .redirectRejected)
        ]
        for (status, expected) in cases {
            var requests = 0
            let tester = OpenAIConnectionTester { request in
                requests += 1
                return response(request, status: status, body: "{\"error\":\"\(testCredential)\"}")
            }
            await assertFailure(expected, tester: tester)
            #expect(requests == 1)
        }
    }

    @Test func networkFailuresAndCancellationAreSanitizedWithoutRetry() async {
        let cases: [(URLError.Code, OpenAIConnectionError)] = [
            (.notConnectedToInternet, .networkUnavailable), (.networkConnectionLost, .networkUnavailable),
            (.cannotFindHost, .networkUnavailable), (.cannotConnectToHost, .networkUnavailable),
            (.dnsLookupFailed, .networkUnavailable), (.timedOut, .timedOut),
            (.cancelled, .cancelled), (.secureConnectionFailed, .connectionFailed)
        ]
        for (code, expected) in cases {
            var requests = 0
            let tester = OpenAIConnectionTester { _ in
                requests += 1
                throw URLError(code, userInfo: [NSLocalizedDescriptionKey: testCredential])
            }
            await assertFailure(expected, tester: tester)
            #expect(requests == 1)
        }
        let cancelled = OpenAIConnectionTester { _ in throw CancellationError() }
        await assertFailure(.cancelled, tester: cancelled)
        let other = OpenAIConnectionTester { _ in
            throw NSError(domain: testCredential, code: 1,
                          userInfo: [NSLocalizedDescriptionKey: testCredential])
        }
        await assertFailure(.connectionFailed, tester: other)
    }

    @Test func alreadyCancelledTaskDoesNotStartARequest() async {
        var requests = 0
        let tester = OpenAIConnectionTester { request in
            requests += 1
            return response(request)
        }
        let task = Task { @MainActor in
            await assertFailure(.cancelled, tester: tester)
        }
        task.cancel()
        await task.value
        #expect(requests == 0)
    }

    @Test func transportConfigurationHasNoPersistentCachesCookiesOrCredentials() {
        let config = OpenAIConnectionTester.sessionConfiguration()
        #expect(config.urlCache == nil)
        #expect(config.httpCookieStorage == nil)
        #expect(!config.httpShouldSetCookies)
        #expect(config.urlCredentialStorage == nil)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(config.timeoutIntervalForRequest == 20)
        #expect(config.timeoutIntervalForResource == 30)
        #expect(!config.waitsForConnectivity)
    }

    @Test func redirectDelegateRejectsSameOriginAndCrossOriginDestinations() async {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let originalURL = URL(string: "https://api.openai.com/v1/models/gpt-5.4-mini")!
        // Merely create a suspended task for the delegate contract; never resume it.
        let task = session.dataTask(with: originalURL)
        let http = HTTPURLResponse(url: originalURL, statusCode: 302,
                                   httpVersion: "HTTP/1.1", headerFields: nil)!
        for destination in ["https://api.openai.com/another-path", "https://example.invalid/"] {
            var next = URLRequest(url: URL(string: destination)!)
            next.setValue("Bearer \(testCredential)", forHTTPHeaderField: "Authorization")
            let redirected: URLRequest? = await withCheckedContinuation { continuation in
                OpenAIRedirectBlocker().urlSession(session, task: task,
                    willPerformHTTPRedirection: http, newRequest: next) { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            #expect(redirected == nil)
        }
    }

    // MARK: - 2.2 providers

    @Test func deepSeekTestSendsOneTokenPingWithBearerKey() async throws {
        var requests: [URLRequest] = []
        let tester = OpenAIConnectionTester { request in
            requests.append(request)
            return response(request, body: "{\"object\":\"chat.completion\",\"choices\":[]}")
        }
        try await tester.testConnection(apiKey: testCredential, modelID: "deepseek-flash", provider: .deepSeek)
        let request = try #require(requests.first)
        #expect(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(testCredential)")
        let body = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body["model"] as? String == "deepseek-flash")
        #expect(body["max_tokens"] as? Int == 1)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 1 && messages[0]["content"] as? String == "ping")
    }

    @Test func claudeTestUsesFreeModelLookupWithAnthropicHeaders() async throws {
        var requests: [URLRequest] = []
        let tester = OpenAIConnectionTester { request in
            requests.append(request)
            return response(request, body: "{\"type\":\"model\",\"id\":\"claude-opus-5-5\"}")
        }
        try await tester.testConnection(apiKey: testCredential, modelID: "claude-opus-5-5", provider: .claude)
        let request = try #require(requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/models/claude-opus-5-5")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == testCredential)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == AIProvider.anthropicVersion)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func providerFailuresMapToChineseReasons() async {
        let cases: [(AIProvider, Int, OpenAIConnectionError)] = [
            (.deepSeek, 401, .authenticationFailed), (.deepSeek, 402, .insufficientBalance),
            (.deepSeek, 400, .modelUnavailable), (.deepSeek, 422, .modelUnavailable),
            (.deepSeek, 429, .rateLimited), (.deepSeek, 503, .serverUnavailable),
            (.claude, 401, .authenticationFailed), (.claude, 404, .modelUnavailable),
            (.claude, 529, .serverUnavailable), (.openAI, 402, .insufficientBalance)
        ]
        for (provider, status, expected) in cases {
            let tester = OpenAIConnectionTester { request in response(request, status: status) }
            do {
                try await tester.testConnection(apiKey: testCredential, modelID: provider.defaultModel, provider: provider)
                Issue.record("预期 \(provider) \(status) 失败")
            } catch {
                #expect(error as? OpenAIConnectionError == expected)
            }
        }
        #expect(OpenAIConnectionError.insufficientBalance.errorDescription?.contains("余额") == true)
        // A Claude 200 that is not a model object is not a success.
        let wrong = OpenAIConnectionTester { request in response(request, body: "{\"type\":\"error\"}") }
        do {
            try await wrong.testConnection(apiKey: testCredential, modelID: "claude-opus-5-5", provider: .claude)
            Issue.record("预期失败")
        } catch {
            #expect(error as? OpenAIConnectionError == .invalidResponse)
        }
    }
}
