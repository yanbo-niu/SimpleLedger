import Foundation
import Testing
@testable import SimpleLedger

/// 3.0 stage 5: the fixed sentences in `Fixtures/ai-eval-3.0.json`, sent to a
/// REAL provider. Skipped unless a key is supplied through the environment,
/// so normal runs never touch the network. Run (keys never go in the repo):
///   TEST_RUNNER_SL_EVAL_PROVIDER=deepseek TEST_RUNNER_SL_EVAL_KEY=… \
///   xcodebuild test … -only-testing:SimpleLedgerTests/Release30LiveAIEvalTests
/// Optional: TEST_RUNNER_SL_EVAL_MODEL. A provider below 90% is marked
/// 不推荐 in Settings by hand after the run.
@MainActor
struct Release30LiveAIEvalTests {
    private static let environment = ProcessInfo.processInfo.environment

    private struct Case: Decodable {
        struct Expectation: Decodable {
            let currency: String?
            let amount: String?
            let asks: Bool?
            let manual: Bool?
        }
        let text: String
        let location: String
        let expect: [Expectation]
    }

    private final class KeyStore: APIKeyStore {
        let key: String
        init(_ key: String) { self.key = key }
        func containsKey() throws -> Bool { true }
        func readKey() throws -> String? { key }
        func saveKey(_ key: String) throws {}
        func deleteKey() throws {}
    }

    @Test(.enabled(if: environment["SL_EVAL_KEY"] != nil))
    func fixedSentencesPassOnTheChosenProvider() async throws {
        let provider = try #require(AIProvider(rawValue: Self.environment["SL_EVAL_PROVIDER"] ?? "openai"))
        let model = Self.environment["SL_EVAL_MODEL"] ?? provider.defaultModel
        let parser = AITransactionParser(keyStore: KeyStore(try #require(Self.environment["SL_EVAL_KEY"])))
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ai-eval-3.0.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        let accounts = [
            ParsingAccount(id: UUID(), name: "DBS", type: .bank, currencies: ["SGD"], primaryCurrency: "SGD"),
            ParsingAccount(id: UUID(), name: "现金", type: .cash, currencies: ["SGD"]),
            ParsingAccount(id: UUID(), name: "日元现金", type: .cash, currencies: ["JPY"]),
        ]
        var passed = 0
        for item in cases {
            let source = RawEntrySourceSnapshot(id: UUID(), originalText: item.text, createdAt: .now,
                                                location: item.location)
            var ok = false
            var seen = "解析失败"
            if let group = try? await parser.parse(source: source, accounts: accounts, modelID: model,
                                                   provider: provider) {
                seen = group.candidates.map {
                    "\($0.currency ?? "-") \($0.actualAmountCents.map { Money.formatted($0) } ?? "?")"
                        + ($0.ambiguities.isEmpty ? "" : " [待确认]")
                }.joined(separator: "；")
                ok = group.candidates.count == item.expect.count
                    && zip(group.candidates, item.expect).allSatisfy { candidate, expected in
                        if expected.manual == true {
                            return candidate.ambiguities.contains(CandidateIssueText.recordTransferManually)
                        }
                        let amount = expected.amount.flatMap { try? Money.parseSigned($0) }
                        let asks = candidate.ambiguities.contains { CandidateIssueText.currencyDoubts.contains($0) }
                        return candidate.currency == expected.currency && candidate.actualAmountCents == amount
                            && asks == (expected.asks ?? false)
                    }
            }
            if ok { passed += 1 }
            print("[\(provider.rawValue) \(model)] \(ok ? "通过" : "不通过")：\(item.text) → \(seen)")
        }
        let rate = Double(passed) / Double(cases.count)
        print("[\(provider.rawValue) \(model)] 通过 \(passed)/\(cases.count)")
        #expect(rate >= 0.9, "通过率 \(passed)/\(cases.count)，低于 90%，建议在设置里标“不推荐”。")
    }
}
