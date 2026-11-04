import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct OpenAIParsingServiceTests {
    private let modelID = "gpt-5.4-mini"
    private let source = RawEntrySourceSnapshot(
        id: UUID(), originalText: "昨天刷卡吃饭5块8，今天妈妈给我500新币。",
        createdAt: ISO8601DateFormatter().date(from: "2026-10-31T16:03:04Z")!)

    private func message(_ text: String = "{\"candidates\":[],\"ambiguities\":[]}") -> [String: Any] {
        ["type": "message", "role": "assistant", "status": "completed",
         "content": [["type": "output_text", "text": text]]]
    }

    private func envelope(output: [[String: Any]]? = nil) -> [String: Any] {
        ["object": "response", "status": "completed", "error": NSNull(),
         "incomplete_details": NSNull(), "output": output ?? [message()]]
    }

    private func response(_ request: URLRequest, status: Int = 200,
                          body: [String: Any]? = nil) throws -> (Data, URLResponse) {
        (try JSONSerialization.data(withJSONObject: body ?? envelope()),
         HTTPURLResponse(url: request.url!, statusCode: status,
                         httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func chineseCandidateRows(bankID: UUID) -> [[String: Any]] {
        [
            ["transactionDate": "2026-10-31", "type": "personalExpense", "category": "meal",
             "description": "刷卡吃饭", "actualAmount": "-5.80", "amountBasis": "sgd",
             "paymentMethod": "sgdAccount",
             "movements": [["accountID": bankID.uuidString, "deltaAmount": "-5.80"]],
             "merchantOrLocation": NSNull(), "notes": NSNull(),
             "sourceExcerpt": "昨天刷卡吃饭5块8", "ambiguities": []],
            ["transactionDate": "2026-11-01", "type": "personalIncome", "category": "familyTransfer",
             "description": "妈妈给生活费", "actualAmount": "500.00", "amountBasis": "sgd",
             "paymentMethod": NSNull(), "movements": [],
             "merchantOrLocation": NSNull(), "notes": NSNull(),
             "sourceExcerpt": "今天妈妈给我500新币", "ambiguities": []]
        ]
    }

    private func assertFailure(_ expected: ParsingError, parser: OpenAITransactionParser,
                               source selectedSource: RawEntrySourceSnapshot? = nil,
                               accounts: [ParsingAccount] = [], model: String? = nil) async {
        do {
            _ = try await parser.parse(source: selectedSource ?? source, accounts: accounts,
                                       modelID: model ?? modelID)
            Issue.record("预期解析失败，但服务返回了候选。")
        } catch {
            #expect(error as? ParsingError == expected)
            #expect(!error.localizedDescription.contains(source.originalText))
        }
    }

    @Test func constructionDoesNotReadCredentialsOrMakeRequests() {
        let store = ParsingTestKeyStore()
        var requests = 0
        _ = OpenAITransactionParser(keyStore: store) { request in
            requests += 1
            return try response(request)
        }
        #expect(store.reads == 0)
        #expect(requests == 0)
    }

    @Test func explicitRequestUsesOnlySelectedSourceAndRealAccountMetadata() async throws {
        let store = ParsingTestKeyStore()
        let account = SGDAccount(name: "DBS 日常卡", type: .bank,
                                 aliases: ["日常银行卡"], initialBalanceCents: 7123456789)
        var requests: [URLRequest] = []
        let parser = OpenAITransactionParser(keyStore: store) { request in
            requests.append(request)
            return try response(request)
        }
        let group = try await parser.parse(source: source, accounts: [ParsingAccount(account)], modelID: modelID)
        #expect(group.source == source)
        #expect(group.candidates.isEmpty)
        #expect(group.requiresUserApproval)
        #expect(store.reads == 1)
        #expect(store.writes == 0)
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.query == nil)
        #expect(request.timeoutInterval == 60)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(store.key!)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        let data = try #require(request.httpBody)
        let rawBody = String(decoding: data, as: UTF8.self)
        #expect(!rawBody.contains(store.key!))
        #expect(!rawBody.contains("7123456789"))
        #expect(rawBody.contains("日常银行卡"))
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == modelID)
        #expect(body["store"] as? Bool == false)
        #expect(body["stream"] as? Bool == false)
        #expect(body["tools"] == nil)
        #expect(body["previous_response_id"] == nil)
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.count == 1)
        let inputText = try #require(input.first?["content"] as? String)
        let payload = try #require(JSONSerialization.jsonObject(with: Data(inputText.utf8)) as? [String: Any])
        #expect(payload["originalText"] as? String == source.originalText)
        #expect(payload["rawEntryID"] as? String == source.id.uuidString)
        #expect(payload["timeZone"] as? String == "Asia/Singapore")
        #expect(payload["createdAt"] as? String == "2026-11-01T00:03:04.000+08:00")
        let accounts = try #require(payload["accounts"] as? [[String: Any]])
        #expect(accounts.count == 1)
        #expect(Set(try #require(accounts.first).keys) == ["id", "name", "type", "aliases"])
        #expect(accounts.first?["id"] as? String == account.id.uuidString)
        #expect(accounts.first?["name"] as? String == account.name)
        #expect(accounts.first?["type"] as? String == "bank")
        #expect(accounts.first?["aliases"] as? [String] == ["日常银行卡"])
        let text = try #require(body["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        #expect(format["strict"] as? Bool == true)
        #expect(format["schema"] is [String: Any])
    }

    @Test func bothSupportedModelsAcceptCompletedStructuredOutputWithReasoningMetadata() async throws {
        for model in SupportedOpenAIModel.allCases {
            let parser = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
                try response(request, body: envelope(output: [
                    ["type": "reasoning", "id": "rs_test", "summary": []], message()
                ]))
            }
            let group = try await parser.parse(source: source, accounts: [], modelID: model.rawValue)
            #expect(group.requiresUserApproval)
            #expect(group.source.createdAt == source.createdAt)
        }
    }

    @Test func twoChineseCandidatesPassFromAPIEnvelopeThroughLocalValidationWithoutApproval() async throws {
        let account = ParsingAccount(id: UUID(), name: "DBS 日常卡", type: .bank)
        let rows = chineseCandidateRows(bankID: account.id)
        let payload = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": []])
        let keyStore = ParsingTestKeyStore()
        let parser = OpenAITransactionParser(keyStore: keyStore) { request in
            try response(request, body: envelope(output: [message(String(decoding: payload, as: UTF8.self))]))
        }
        let group = try await parser.parse(source: source, accounts: [account], modelID: modelID)
        #expect(group.source == source)
        #expect(group.candidates.count == 2)
        #expect(group.requiresUserApproval)
        #expect(group.validationStatus == .awaitingConfirmation)
        let expense = try #require(group.candidates.first)
        let income = try #require(group.candidates.last)
        #expect(expense.id != income.id)
        #expect(expense.actualAmountCents == -580)
        #expect(expense.type == .personalExpense && expense.category == .meal)
        #expect(expense.transactionDescription == "刷卡吃饭")
        #expect(expense.paymentMethod == .sgdAccount)
        #expect(expense.movements == [ParsedAccountMovement(accountID: account.id, deltaCents: -580)])
        #expect(expense.sourceExcerpt == "昨天刷卡吃饭5块8")
        #expect(expense.transactionDate == ISO8601DateFormatter().date(from: "2026-10-30T16:00:00Z"))
        #expect(income.actualAmountCents == 50_000)
        #expect(income.type == .personalIncome && income.category == .familyTransfer)
        #expect(income.transactionDescription == "妈妈给生活费")
        #expect(income.paymentMethod == nil && income.movements.isEmpty)
        #expect(income.sourceExcerpt == "今天妈妈给我500新币")
        #expect(income.transactionDate == ISO8601DateFormatter().date(from: "2026-10-31T16:00:00Z"))
        #expect(expense.ambiguities.isEmpty && income.ambiguities.isEmpty)
        #expect(keyStore.writes == 0)
    }

    @Test func invalidSecondCandidateRejectsWholeEnvelopeWithoutWritingStoredSourceOrLedger() async throws {
        let schema = Schema([RawEntry.self, SGDAccount.self, LedgerTransaction.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let writer = ModelContext(container)
        writer.autosaveEnabled = false
        let entry = RawEntry(id: source.id, originalText: source.originalText, createdAt: source.createdAt)
        let bank = SGDAccount(name: "DBS 日常卡", type: .bank, initialBalanceCents: 12_345)
        writer.insert(entry)
        writer.insert(bank)
        try writer.save()
        let snapshot = RawEntrySourceSnapshot(entry)
        let account = ParsingAccount(bank)
        var foreignAccount = chineseCandidateRows(bankID: bank.id)
        foreignAccount[1]["paymentMethod"] = "sgdAccount"
        foreignAccount[1]["movements"] = [["accountID": UUID().uuidString, "deltaAmount": "500.00"]]
        var missingKey = chineseCandidateRows(bankID: bank.id)
        missingKey[1].removeValue(forKey: "notes")
        let keyStore = ParsingTestKeyStore()
        let cases: [([[String: Any]], ParsingError)] = [
            (foreignAccount, .invalidCandidate), (missingKey, .invalidResponse)
        ]
        for (rows, expected) in cases {
            let payload = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": []])
            let parser = OpenAITransactionParser(keyStore: keyStore) { request in
                try response(request, body: envelope(output: [message(String(decoding: payload, as: UTF8.self))]))
            }
            var returnedGroup: ParsedCandidateGroup?
            do {
                returnedGroup = try await parser.parse(source: snapshot, accounts: [account], modelID: modelID)
                Issue.record("第二笔候选无效时，不能返回第一笔作为部分成功结果。")
            } catch {
                #expect(error as? ParsingError == expected)
            }
            #expect(returnedGroup == nil)
            let reader = ModelContext(container)
            reader.autosaveEnabled = false
            let entries = try reader.fetch(FetchDescriptor<RawEntry>())
            let stored = try #require(entries.first)
            #expect(entries.count == 1)
            #expect(RawEntrySourceSnapshot(stored) == snapshot)
            #expect(stored.status == .notTranscribed)
            #expect(stored.updatedAt == snapshot.createdAt)
            #expect(stored.errorMessage == nil && stored.linkedTransactionIDs.isEmpty)
            #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            let banks = try reader.fetch(FetchDescriptor<SGDAccount>())
            #expect(banks.count == 1)
            #expect(banks.first?.id == account.id && banks.first?.initialBalanceCents == 12_345)
            #expect(keyStore.writes == 0)
        }
    }

    @Test func invalidSourceAndOversizedInputAreRejectedBeforeKeychainOrNetwork() async {
        let store = ParsingTestKeyStore()
        var requests = 0
        let parser = OpenAITransactionParser(keyStore: store) { request in
            requests += 1
            return try response(request)
        }
        for text in ["", " \n\t　"] {
            await assertFailure(.invalidInput, parser: parser,
                source: RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: source.createdAt))
        }
        await assertFailure(.invalidInput, parser: parser,
            source: RawEntrySourceSnapshot(id: UUID(), originalText: "午饭5.8", createdAt: Date(timeIntervalSinceReferenceDate: .nan)))
        await assertFailure(.inputTooLong, parser: parser,
            source: RawEntrySourceSnapshot(id: UUID(), originalText: String(repeating: "餐", count: 8_001), createdAt: source.createdAt))
        #expect(store.reads == 0)
        #expect(requests == 0)
    }

    @Test func invalidAccountsAndModelsNeverReadKeyOrStartNetwork() async {
        let store = ParsingTestKeyStore()
        var requests = 0
        let parser = OpenAITransactionParser(keyStore: store) { request in
            requests += 1
            return try response(request)
        }
        let account = ParsingAccount(id: UUID(), name: "银行卡", type: .bank)
        await assertFailure(.invalidAccounts, parser: parser, accounts: [account, account])
        await assertFailure(.invalidAccounts, parser: parser,
                            accounts: [ParsingAccount(id: UUID(), name: " ", type: .cash)])
        for model in ["", "unknown", "gpt-5.4-mini/../../responses", "gpt-5.4-mini?secret=value", store.key!] {
            await assertFailure(.unsupportedModel, parser: parser, model: model)
        }
        #expect(store.reads == 0)
        #expect(requests == 0)
    }

    @Test func missingInvalidAndInaccessibleKeysNeverStartNetwork() async {
        var requests = 0
        for key in [nil, "", "contains space", "line\r\nAuthorization: injected", "中文"] as [String?] {
            let store = ParsingTestKeyStore(key: key)
            let parser = OpenAITransactionParser(keyStore: store) { request in
                requests += 1
                return try response(request)
            }
            await assertFailure(key == nil || key == "" ? .missingCredentials : .invalidCredentials, parser: parser)
        }
        let store = ParsingTestKeyStore()
        store.failRead = true
        let parser = OpenAITransactionParser(keyStore: store) { request in
            requests += 1
            return try response(request)
        }
        await assertFailure(.keyUnavailable, parser: parser)
        #expect(requests == 0)
    }

    @Test func HTTPFailuresAreSanitizedAndNeverRetried() async {
        let cases: [(Int, ParsingError)] = [
            (201, .invalidResponse), (400, .invalidResponse), (401, .authenticationFailed),
            (403, .forbidden), (404, .modelUnavailable), (429, .rateLimited),
            (500, .serverUnavailable), (503, .serverUnavailable),
            (301, .redirectRejected), (302, .redirectRejected), (307, .redirectRejected)
        ]
        for (status, expected) in cases {
            let store = ParsingTestKeyStore()
            var requests = 0
            let parser = OpenAITransactionParser(keyStore: store) { request in
                requests += 1
                return try response(request, status: status, body: ["error": store.key!, "memo": source.originalText])
            }
            await assertFailure(expected, parser: parser)
            #expect(requests == 1)
            #expect(!expected.localizedDescription.contains(store.key!))
        }
    }

    @Test func networkFailuresAreSanitizedAndNeverRetried() async {
        let cases: [(URLError.Code, ParsingError)] = [
            (.notConnectedToInternet, .networkUnavailable), (.networkConnectionLost, .networkUnavailable),
            (.cannotFindHost, .networkUnavailable), (.cannotConnectToHost, .networkUnavailable),
            (.dnsLookupFailed, .networkUnavailable), (.timedOut, .timedOut),
            (.cancelled, .cancelled), (.secureConnectionFailed, .requestFailed)
        ]
        for (code, expected) in cases {
            let store = ParsingTestKeyStore()
            var requests = 0
            let parser = OpenAITransactionParser(keyStore: store) { _ in
                requests += 1
                throw URLError(code, userInfo: [NSLocalizedDescriptionKey: store.key! + source.originalText])
            }
            await assertFailure(expected, parser: parser)
            #expect(requests == 1)
        }
        let unknown = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { _ in
            throw NSError(domain: "private response", code: 9,
                          userInfo: [NSLocalizedDescriptionKey: source.originalText])
        }
        await assertFailure(.requestFailed, parser: unknown)
    }

    @Test func rejectsNonHTTPAndUnexpectedResponseURLs() async {
        let nonHTTP = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0,
                                textEncodingName: nil))
        }
        await assertFailure(.invalidResponse, parser: nonHTTP)
        let wrongURL = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { _ in
            (Data(), HTTPURLResponse(url: URL(string: "https://example.invalid/")!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!)
        }
        await assertFailure(.invalidResponse, parser: wrongURL)
    }

    @Test func incompleteAndRefusedResponsesNeverReturnPartialCandidates() async {
        var incomplete = envelope()
        incomplete["status"] = "incomplete"
        incomplete["incomplete_details"] = ["reason": "max_output_tokens"]
        let parser = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            try response(request, body: incomplete)
        }
        await assertFailure(.incompleteResponse, parser: parser)
        var refusal = message()
        refusal["content"] = [["type": "refusal", "refusal": source.originalText]]
        let refusing = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            try response(request, body: envelope(output: [refusal]))
        }
        await assertFailure(.refused, parser: refusing)
        var unfinished = message()
        unfinished["status"] = "in_progress"
        let ongoing = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            try response(request, body: envelope(output: [unfinished]))
        }
        await assertFailure(.incompleteResponse, parser: ongoing)
    }

    @Test func rejectsMalformedEnvelopeUnexpectedToolsAndAmbiguousOutputMessages() async {
        var wrongObject = envelope(); wrongObject["object"] = "chat.completion"
        var failed = envelope(); failed["status"] = "failed"
        var errored = envelope(); errored["error"] = ["message": source.originalText]
        var incomplete = envelope(); incomplete["incomplete_details"] = ["reason": "max_output_tokens"]
        var wrongRole = message(); wrongRole["role"] = "user"
        var twoParts = message()
        twoParts["content"] = [["type": "output_text", "text": "{}"], ["type": "output_text", "text": "{}"]]
        var unsupportedPart = message(); unsupportedPart["content"] = [["type": "audio", "text": "{}"]]
        let bodies: [[String: Any]] = [
            [:], wrongObject, failed, errored, incomplete, envelope(output: []),
            envelope(output: [message(), message()]), envelope(output: [wrongRole]),
            envelope(output: [twoParts]), envelope(output: [unsupportedPart]),
            envelope(output: [message(" \n")]),
            envelope(output: [["type": "function_call", "name": "publish_transaction"], message()])
        ]
        for body in bodies {
            let parser = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
                try response(request, body: body)
            }
            await assertFailure(.invalidResponse, parser: parser)
        }
        let malformed = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            (Data("not json".utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                  httpVersion: nil, headerFields: nil)!)
        }
        await assertFailure(.invalidResponse, parser: malformed)
    }

    @Test func rejectsOversizedTransportDataBeforeDecoding() async {
        let parser = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            (Data(repeating: 32, count: ParsingContract.maximumResponseBytes + 1),
             HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        await assertFailure(.responseTooLarge, parser: parser)
    }

    @Test func cancellationBeforeRequestDoesNotReadKeyOrCallTransport() async {
        let store = ParsingTestKeyStore()
        var requests = 0
        let parser = OpenAITransactionParser(keyStore: store) { request in
            requests += 1
            return try response(request)
        }
        let task = Task { @MainActor in
            await assertFailure(.cancelled, parser: parser)
        }
        task.cancel()
        await task.value
        #expect(store.reads == 0)
        #expect(requests == 0)
    }

    @Test func cancellationAfterTransportDiscardsLateSuccessfulOutput() async {
        var requests = 0
        let parser = OpenAITransactionParser(keyStore: ParsingTestKeyStore()) { request in
            requests += 1
            withUnsafeCurrentTask { $0?.cancel() }
            return try response(request)
        }
        let task = Task { @MainActor in
            await assertFailure(.cancelled, parser: parser)
        }
        await task.value
        #expect(requests == 1)
    }

    @Test func ephemeralTransportHasNoPersistentCachesCookiesOrCredentials() {
        let config = OpenAITransactionParser.sessionConfiguration()
        #expect(config.urlCache == nil)
        #expect(config.httpCookieStorage == nil)
        #expect(config.urlCredentialStorage == nil)
        #expect(!config.httpShouldSetCookies)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(config.timeoutIntervalForRequest == 60)
        #expect(config.timeoutIntervalForResource == 90)
        #expect(!config.waitsForConnectivity)
    }

    @Test func receivingBytesRejectsLimitPlusOneWithoutTruncatingSuccessfulOutput() async throws {
        let exact = AsyncStream<UInt8> { continuation in
            for _ in 0..<ParsingContract.maximumResponseBytes { continuation.yield(65) }
            continuation.finish()
        }
        let data = try await OpenAITransactionParser.boundedData(from: exact)
        #expect(data.count == ParsingContract.maximumResponseBytes)
        #expect(data.first == 65 && data.last == 65)
        let oversized = AsyncStream<UInt8> { continuation in
            for _ in 0...ParsingContract.maximumResponseBytes { continuation.yield(65) }
            continuation.finish()
        }
        do {
            _ = try await OpenAITransactionParser.boundedData(from: oversized)
            Issue.record("超长流应被拒绝，不能截断成成功结果。")
        } catch {
            #expect(error as? ParsingError == .responseTooLarge)
        }
    }
}

@MainActor
private final class ParsingTestKeyStore: APIKeyStore {
    var key: String?
    var reads = 0
    var writes = 0
    var failRead = false

    init(key: String? = UUID().uuidString + UUID().uuidString) { self.key = key }
    func containsKey() throws -> Bool { key != nil }
    func readKey() throws -> String? {
        reads += 1
        if failRead { throw KeychainStoreError.readFailed }
        return key
    }
    func saveKey(_ key: String) throws { writes += 1; self.key = key }
    func deleteKey() throws { writes += 1; key = nil }
}
