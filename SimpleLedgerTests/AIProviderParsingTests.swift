import Foundation
import Testing
@testable import SimpleLedger

/// 2.2: DeepSeek (Chat Completions) and Claude (Messages API) request shapes,
/// response extraction and tolerant JSON parsing. No network requests.
@MainActor
struct AIProviderParsingTests {
    private let source = RawEntrySourceSnapshot(
        id: UUID(), originalText: "今天刷卡吃饭5块8",
        createdAt: ISO8601DateFormatter().date(from: "2026-11-13T04:00:00Z")!)
    private let bank = ParsingAccount(id: UUID(), name: "DBS", type: .bank)

    private final class KeyStore: APIKeyStore {
        let key = UUID().uuidString + UUID().uuidString
        func containsKey() throws -> Bool { true }
        func readKey() throws -> String? { key }
        func saveKey(_ key: String) throws {}
        func deleteKey() throws {}
    }

    /// Deliberately loose: no amountBasis/merchant/notes/ambiguities (the 3.0
    /// currency fields are required and present), a numeric
    /// amount, wrapped in prose and a code fence as non-OpenAI models often do.
    private var looseCandidateText: String {
        """
        好的，以下是解析结果：
        ```json
        {"candidates":[{"transactionDate":"2026-11-13","type":"personalExpense","category":"meal",
          "description":"吃饭","actualAmount":-5.8,"paymentMethod":"sgdAccount",
          "movements":[{"accountID":"\(bank.id.uuidString)","deltaAmount":"-5.80"}],
          "sourceExcerpt":"今天刷卡吃饭5块8","currency":null,"currencyText":null,"extra":"ignored"}],
         "summary":"识别为一笔支出：吃饭 5.80 新币。"}
        ```
        如有问题请告诉我 {不是 JSON}
        """
    }

    private func http(_ request: URLRequest, status: Int = 200, json: Any) throws -> (Data, URLResponse) {
        (try JSONSerialization.data(withJSONObject: json),
         HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func deepSeekReply(_ content: String, finish: String = "stop") -> [String: Any] {
        ["object": "chat.completion",
         "choices": [["index": 0, "finish_reason": finish,
                      "message": ["role": "assistant", "content": content,
                                  "reasoning_content": "思考过程不参与解析"]]]]
    }

    private func claudeReply(_ text: String, stop: String = "end_turn") -> [String: Any] {
        ["type": "message", "role": "assistant", "stop_reason": stop,
         "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]]]
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    }

    @Test func deepSeekRequestUsesChatCompletionsJSONModeAndPromptSchema() async throws {
        var seen: [URLRequest] = []
        let store = KeyStore()
        let parser = AITransactionParser(keyStore: store) { request in
            seen.append(request)
            return try http(request, json: deepSeekReply(looseCandidateText))
        }
        let group = try await parser.parse(source: source, accounts: [bank], modelID: "deepseek-flash",
                                           provider: .deepSeek)
        let request = try #require(seen.first)
        #expect(seen.count == 1)
        #expect(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(store.key)")
        let json = try body(request)
        #expect(json["model"] as? String == "deepseek-flash")
        #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_object")
        #expect(json["text"] == nil && json["store"] == nil)
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["system", "user"])
        let system = try #require(messages[0]["content"] as? String)
        #expect(system.contains("JSON Schema") && system.contains("sourceExcerpt"))
        #expect((messages[1]["content"] as? String)?.contains(source.originalText) == true)

        let candidate = try #require(group.candidates.first)
        #expect(group.candidates.count == 1)
        #expect(candidate.actualAmountCents == -580)
        #expect(candidate.amountBasis == .sgd)
        #expect(candidate.movements.first?.deltaCents == -580)
        #expect(candidate.merchantOrLocation == nil)
        #expect(group.summary == "识别为一笔支出：吃饭 5.80 新币。")
        #expect(group.requiresUserApproval)
    }

    @Test func claudeRequestUsesMessagesAPIAndSkipsThinkingBlocks() async throws {
        var seen: [URLRequest] = []
        let store = KeyStore()
        let parser = AITransactionParser(keyStore: store) { request in
            seen.append(request)
            return try http(request, json: claudeReply(looseCandidateText))
        }
        let group = try await parser.parse(source: source, accounts: [bank], modelID: "claude-opus-5-5",
                                           provider: .claude)
        let request = try #require(seen.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == store.key)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == AIProvider.anthropicVersion)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let json = try body(request)
        #expect(json["model"] as? String == "claude-opus-5-5")
        #expect(json["max_tokens"] as? Int == 16_000)
        #expect((json["system"] as? String)?.contains("JSON Schema") == true)
        #expect(json["temperature"] == nil && json["response_format"] == nil)
        #expect((json["messages"] as? [[String: Any]])?.first?["role"] as? String == "user")
        #expect(group.candidates.first?.actualAmountCents == -580)
    }

    @Test func providerStopReasonsAndBlankContentFailSafely() async {
        let cases: [(AIProvider, [String: Any], ParsingError)] = [
            (.deepSeek, deepSeekReply("{}", finish: "length"), .incompleteResponse),
            (.deepSeek, deepSeekReply("{}", finish: "content_filter"), .refused),
            (.deepSeek, deepSeekReply("   "), .invalidResponse),
            (.deepSeek, deepSeekReply("没有 JSON"), .invalidResponse),
            (.claude, claudeReply("{}", stop: "max_tokens"), .incompleteResponse),
            (.claude, claudeReply("{}", stop: "refusal"), .refused),
            (.claude, ["type": "error"], .invalidResponse)
        ]
        for (provider, reply, expected) in cases {
            let parser = AITransactionParser(keyStore: KeyStore()) { request in
                try http(request, json: reply)
            }
            do {
                _ = try await parser.parse(source: source, accounts: [], modelID: provider.defaultModel,
                                           provider: provider)
                Issue.record("预期失败：\(provider) \(expected)")
            } catch {
                #expect(error as? ParsingError == expected)
            }
        }
    }

    @Test func rejectedRequestsAreClassifiedWithoutShowingTheBody() async {
        let store = KeyStore()
        let cases: [(Int, String, ParsingError)] = [
            (402, "{}", .insufficientBalance),
            (400, "{\"error\":{\"message\":\"Your credit balance is too low \(store.key)\"}}", .insufficientBalance),
            (400, "{\"error\":{\"message\":\"Model Not Exist\"}}", .modelUnavailable),
            (422, "{\"error\":\"bad\"}", .invalidResponse),
            (529, "{}", .serverUnavailable)
        ]
        for (status, text, expected) in cases {
            let parser = AITransactionParser(keyStore: store) { request in
                (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status,
                                                  httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            do {
                _ = try await parser.parse(source: source, accounts: [], modelID: "deepseek-flash", provider: .deepSeek)
                Issue.record("预期失败：\(status)")
            } catch {
                #expect(error as? ParsingError == expected)
                #expect(!error.localizedDescription.contains(store.key))
            }
        }
    }

    @Test func lenientNormalizerFillsUnknownsWithoutInventingValues() throws {
        let text = """
        {"candidates":[
          {"description":"午饭","sourceExcerpt":"今天刷卡吃饭5块8"},
          {"actualAmount":"-3"},
          "不是对象"
        ]}
        """
        let data = try LenientCandidateJSON.normalize(text)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(root["candidates"] as? [[String: Any]])
        #expect(rows.count == 1)
        #expect(rows[0]["actualAmount"] is NSNull)
        #expect(rows[0]["amountBasis"] as? String == "unknown")
        #expect(rows[0]["movements"] as? [Any] != nil && (rows[0]["movements"] as? [Any])?.isEmpty == true)
        #expect(rows[0]["transactionDate"] is NSNull)
        #expect((root["ambiguities"] as? [String])?.first?.contains("2 笔候选内容不完整") == true)
        // The normalized result passes the strict validator, which then asks
        // for the missing amount instead of filling 0.
        let group = try ParsingCandidateValidator.decode(data, source: source, accounts: [])
        #expect(group.candidates[0].actualAmountCents == nil)
        #expect(group.candidates[0].ambiguities.contains("请补充明确的实际个人收支 SGD 金额。"))
    }

    @Test func lenientNormalizerRejectsMissingCandidatesAndKeepsStringsIntact() throws {
        #expect(throws: ParsingError.invalidResponse) { try LenientCandidateJSON.normalize("没有结果") }
        #expect(throws: ParsingError.invalidResponse) { try LenientCandidateJSON.normalize("{\"items\":[]}") }
        // Braces inside strings do not end the object early.
        let object = LenientCandidateJSON.extractObject(from: "前缀 {\"a\":\"}{\\\"\",\"b\":{\"c\":1}} 后缀 }")
        #expect(object == "{\"a\":\"}{\\\"\",\"b\":{\"c\":1}}")
        // Three-decimal numbers are not silently rounded; the cent parser rejects them.
        let data = try LenientCandidateJSON.normalize(
            "{\"candidates\":[{\"description\":\"吃饭\",\"sourceExcerpt\":\"今天刷卡吃饭5块8\",\"actualAmount\":-5.805}]}")
        #expect(throws: ParsingError.self) {
            try ParsingCandidateValidator.decode(data, source: source, accounts: [])
        }
    }
}
