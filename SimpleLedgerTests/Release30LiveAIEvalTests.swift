import Foundation
import Testing
@testable import SimpleLedger

/// 3.0: the fixed sentences in `Fixtures/ai-eval-3.0.json`, sent to a REAL
/// provider. Skipped unless a key is supplied through the environment, so
/// normal runs never touch the network. Run (keys never go in the repo):
///   TEST_RUNNER_SL_EVAL_PROVIDER=deepseek TEST_RUNNER_SL_EVAL_KEY=… \
///   xcodebuild test … -only-testing:SimpleLedgerTests/Release30LiveAIEvalTests
/// Optional: TEST_RUNNER_SL_EVAL_MODEL, TEST_RUNNER_SL_EVAL_ROUNDS (default 3),
/// TEST_RUNNER_SL_EVAL_REGION (Qwen region ID), TEST_RUNNER_SL_EVAL_BASE_URL
/// (custom provider), TEST_RUNNER_SL_EVAL_REPORT (path for a JSON report).
///
/// Scoring (标准答案和判分规则 2026-12-08 用户确认，跑之前定好，跑完不改):
/// a sentence passes only when the number and order of candidates match and
/// every candidate has the right type, amount (with sign), currency, no
/// currency doubt, the saved day as its date, and — only where the sentence
/// names an account — the right account(s). Category is scored separately and
/// never decides a pass; an empty `categories` list is not scored.
@MainActor
struct Release30LiveAIEvalTests {
    nonisolated private static let environment = ProcessInfo.processInfo.environment

    private struct Case: Decodable {
        struct End: Decodable {
            let account: String
            let amount: String
        }
        struct Expectation: Decodable {
            let type: String
            let currency: String
            let amount: String?
            let account: String?
            let from: End?
            let to: End?
            let movementIfAny: String?
            let categories: [String]?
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

    /// Token counts read from each response body's `usage` (the only thing
    /// read besides what the parser itself reads; the key is never touched).
    @MainActor
    private final class UsageMeter {
        var input = 0
        var output = 0
        var cached = 0
        var calls = 0

        func record(_ data: Data) {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let usage = object["usage"] as? [String: Any] else { return }
            calls += 1
            // Responses API / Anthropic: input_tokens, output_tokens;
            // Chat Completions: prompt_tokens, completion_tokens.
            input += (usage["input_tokens"] as? Int) ?? (usage["prompt_tokens"] as? Int) ?? 0
            output += (usage["output_tokens"] as? Int) ?? (usage["completion_tokens"] as? Int) ?? 0
            let details = (usage["input_tokens_details"] as? [String: Any])
                ?? (usage["prompt_tokens_details"] as? [String: Any])
            cached += (details?["cached_tokens"] as? Int)
                ?? (usage["prompt_cache_hit_tokens"] as? Int)
                ?? (usage["cache_read_input_tokens"] as? Int) ?? 0
        }
    }

    private static func cents(_ text: String?) -> Int64? {
        text.flatMap { try? Money.parseSigned($0) }
    }

    @Test(.enabled(if: environment["SL_EVAL_KEY"] != nil))
    func fixedSentencesOnTheChosenProvider() async throws {
        let provider = try #require(AIProvider(rawValue: Self.environment["SL_EVAL_PROVIDER"] ?? "openai"))
        let model = Self.environment["SL_EVAL_MODEL"] ?? provider.defaultModel
        let rounds = max(1, Int(Self.environment["SL_EVAL_ROUNDS"] ?? "") ?? 3)
        let defaults = try #require(UserDefaults(suiteName: "Release30LiveAIEval-\(UUID().uuidString)"))
        if let region = Self.environment["SL_EVAL_REGION"] { defaults.set(region, forKey: provider.regionPreferenceKey) }
        if let base = Self.environment["SL_EVAL_BASE_URL"] {
            defaults.set(base, forKey: AIProvider.customBaseURLPreferenceKey)
        }
        let meter = UsageMeter()
        let parser = AITransactionParser(
            keyStore: KeyStore(try #require(Self.environment["SL_EVAL_KEY"])),
            transport: { request in
                let configuration = AITransactionParser.sessionConfiguration()
                configuration.timeoutIntervalForRequest = request.timeoutInterval
                configuration.timeoutIntervalForResource = request.timeoutInterval + 60
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                let (data, response) = try await session.data(for: request)
                meter.record(data)
                return (data, response)
            },
            defaults: defaults)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ai-eval-3.0.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        let accounts = [
            ParsingAccount(id: UUID(), name: "DBS", type: .bank, currencies: ["SGD"], primaryCurrency: "SGD"),
            ParsingAccount(id: UUID(), name: "现金", type: .cash, currencies: ["SGD"]),
            ParsingAccount(id: UUID(), name: "日元现金", type: .cash, currencies: ["JPY"]),
        ]
        let names = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        let calendar = ParsingContract.calendar
        let tag = "[\(provider.rawValue) \(model)]"

        var passedPerRound: [Int] = []
        var categoryRight = 0
        var categoryScored = 0
        var report: [[String: Any]] = []

        for round in 1...rounds {
            var passed = 0
            for (index, item) in cases.enumerated() {
                let createdAt = Date()
                let source = RawEntrySourceSnapshot(id: UUID(), originalText: item.text, createdAt: createdAt,
                                                    location: item.location)
                var problems: [String] = []
                var seen = ""
                do {
                    let group = try await parser.parse(source: source, accounts: accounts, modelID: model,
                                                       provider: provider)
                    seen = group.candidates.map { candidate in
                        var parts = [candidate.type?.rawValue ?? "无类型", candidate.currency ?? "-",
                                     candidate.actualAmountCents.map { Money.formatted($0) } ?? "?",
                                     candidate.category?.rawValue ?? "无分类"]
                        let moves = candidate.movements.map {
                            "\($0.accountID.flatMap { names[$0] } ?? "未指定") \($0.deltaCents.map { Money.formatted($0) } ?? "?")"
                        }
                        if !moves.isEmpty { parts.append("账户[" + moves.joined(separator: "，") + "]") }
                        if let second = candidate.secondCurrency { parts.append("转入币种 \(second)") }
                        if !candidate.ambiguities.isEmpty { parts.append("提示[" + candidate.ambiguities.joined(separator: "｜") + "]") }
                        return parts.joined(separator: " ")
                    }.joined(separator: "；")
                    if group.candidates.count != item.expect.count {
                        problems.append("笔数：应为 \(item.expect.count)，AI 给 \(group.candidates.count)")
                    }
                    for (number, (candidate, expected)) in zip(group.candidates, item.expect).enumerated() {
                        let label = item.expect.count > 1 ? "第\(number + 1)笔" : ""
                        if candidate.type?.rawValue != expected.type {
                            problems.append("\(label)类型：应为 \(expected.type)，AI 给 \(candidate.type?.rawValue ?? "无")")
                        }
                        if candidate.currency != expected.currency {
                            problems.append("\(label)币种：应为 \(expected.currency)，AI 给 \(candidate.currency ?? "无")")
                        }
                        if candidate.ambiguities.contains(where: { CandidateIssueText.currencyDoubts.contains($0) }) {
                            problems.append("\(label)多了“币种待确认”")
                        }
                        if let date = candidate.transactionDate {
                            if !calendar.isDate(date, inSameDayAs: createdAt) {
                                problems.append("\(label)日期：不是保存日")
                            }
                        } else {
                            problems.append("\(label)日期：缺")
                        }
                        if let amount = expected.amount, candidate.actualAmountCents != Self.cents(amount) {
                            problems.append("\(label)金额：应为 \(amount)，AI 给 \(candidate.actualAmountCents.map { Money.formatted($0) } ?? "无")")
                        }
                        if let account = expected.account {
                            let got = candidate.movements.first?.accountID.flatMap { names[$0] } ?? "未指定"
                            if got != account || candidate.movements.count != 1 {
                                problems.append("\(label)账户：应为 \(account)，AI 给 \(got)")
                            }
                        }
                        for (end, position, word) in [(expected.from, 0, "转出"), (expected.to, 1, "转入")] {
                            guard let end else { continue }
                            let movement = candidate.movements.indices.contains(position) ? candidate.movements[position] : nil
                            let got = movement?.accountID.flatMap { names[$0] } ?? "未指定"
                            if got != end.account || movement?.deltaCents != Self.cents(end.amount) {
                                problems.append("\(label)\(word)：应为 \(end.account) \(end.amount)，AI 给 \(got) \(movement?.deltaCents.map { Money.formatted($0) } ?? "无")")
                            }
                        }
                        if expected.from != nil || expected.to != nil, candidate.secondCurrency != nil {
                            problems.append("\(label)转入币种：应与转出相同，AI 给 \(candidate.secondCurrency!)")
                        }
                        if let amount = expected.movementIfAny, let movement = candidate.movements.first,
                           movement.deltaCents != Self.cents(amount) {
                            problems.append("\(label)账户变化：应为 \(amount)，AI 给 \(movement.deltaCents.map { Money.formatted($0) } ?? "无")")
                        }
                        // Secondary: category, scored on its own.
                        if let allowed = expected.categories, !allowed.isEmpty {
                            categoryScored += 1
                            if let category = candidate.category?.rawValue, allowed.contains(category) { categoryRight += 1 }
                        }
                    }
                } catch {
                    problems.append("解析失败：\(error)")
                    seen = "（无结果）"
                    // Still count the categories this sentence would have scored.
                    categoryScored += item.expect.filter { !($0.categories ?? []).isEmpty }.count
                }
                let ok = problems.isEmpty
                if ok { passed += 1 }
                print("\(tag) 第\(round)轮 #\(index + 1) \(ok ? "通过" : "不通过")：\(item.text) → \(seen)"
                      + (ok ? "" : "｜错在：" + problems.joined(separator: "；")))
                report.append(["round": round, "index": index + 1, "text": item.text, "passed": ok,
                               "seen": seen, "problems": problems])
            }
            passedPerRound.append(passed)
            print("\(tag) 第\(round)轮 通过 \(passed)/\(cases.count)")
        }

        let average = Double(passedPerRound.reduce(0, +)) / Double(rounds)
        print("\(tag) 各轮：\(passedPerRound.map { "\($0)/\(cases.count)" }.joined(separator: "，"))；平均 \(String(format: "%.2f", average))/\(cases.count)")
        print("\(tag) 分类：\(categoryRight)/\(categoryScored)")
        print("\(tag) token：请求 \(meter.calls) 次，输入 \(meter.input)（其中缓存命中 \(meter.cached)），输出 \(meter.output)")
        if let path = Self.environment["SL_EVAL_REPORT"] {
            let summary: [String: Any] = [
                "provider": provider.rawValue, "model": model, "rounds": passedPerRound, "total": cases.count,
                "categoryRight": categoryRight, "categoryScored": categoryScored,
                "calls": meter.calls, "inputTokens": meter.input, "cachedTokens": meter.cached,
                "outputTokens": meter.output, "results": report
            ]
            let data = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path))
        }
        #expect(average / Double(cases.count) >= 0.9,
                "平均通过 \(average)/\(cases.count)，低于 90%，建议在设置里标“不推荐”。")
    }
}
