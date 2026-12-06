import Foundation
import Testing
@testable import SimpleLedger

/// Controlled API responses verify request context and the candidate contract.
/// They do not assert that a live model always interprets these sentences correctly.
@MainActor
struct AccountInferenceTests {
    private typealias JSON = [String: Any]
    private let bank = ParsingAccount(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                                      name: "DBS", type: .bank, aliases: ["我的银行卡"])
    private let transit = ParsingAccount(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                                         name: "Concession Card", type: .transportCard,
                                         aliases: ["学生优惠卡"])
    private let otherBank = ParsingAccount(id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                                           name: "OCBC", type: .bank)

    private func source(_ text: String) -> RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: UUID(), originalText: text,
            createdAt: ISO8601DateFormatter().date(from: "2026-11-05T12:00:00+08:00")!)
    }

    private func row(_ excerpt: String, description: String? = nil,
                     actual: String, category: String? = "transport",
                     type: String = "personalExpense", account: UUID? = nil,
                     delta: String? = nil, rmb: Bool = false,
                     currency: Any = NSNull(), currencyText: Any = NSNull()) -> JSON {
        ["transactionDate": "2026-11-05", "type": type,
         "category": category ?? NSNull() as Any, "description": description ?? excerpt,
         "actualAmount": actual, "amountBasis": rmb ? "explicitSGDEquivalent" : "sgd",
         "paymentMethod": rmb ? "rmb" : account == nil ? NSNull() as Any : "sgdAccount",
         "movements": account.map { [["accountID": $0.uuidString, "deltaAmount": delta ?? actual]] } ?? [],
         "merchantOrLocation": NSNull(), "notes": NSNull(),
         "sourceExcerpt": excerpt, "ambiguities": [String](),
         // 3.0: live responses carry the currency fields.
         "currency": currency, "currencyText": currencyText]
    }

    private func preference(account: ParsingAccount, category: TransactionCategory? = .transport,
                            corrected: Int = 3, approved: Int = 1, score: Int = 10,
                            direction: String = "outflow") -> PaymentPreferenceSummary {
        PaymentPreferenceSummary(transactionType: .personalExpense, category: category,
            accountID: account.id, accountType: account.type, direction: direction,
            correctedCount: corrected, approvedCount: approved, score: score)
    }

    private func requestPayload(_ request: URLRequest) throws -> JSON {
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? JSON)
        let input = try #require(body["input"] as? [JSON])
        let text = try #require(input.first?["content"] as? String)
        return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
    }

    private func parse(_ text: String, rows: [JSON], accounts: [ParsingAccount]? = nil,
                       preferences: [PaymentPreferenceSummary] = [],
                       inspect: ((URLRequest) throws -> Void)? = nil) async throws -> ParsedCandidateGroup {
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        var requests = 0
        let parser = AITransactionParser(keyStore: AccountInferenceTestKeyStore()) { request in
            requests += 1
            try inspect?(request)
            let envelope: JSON = [
                "object": "response", "status": "completed", "error": NSNull(),
                "incomplete_details": NSNull(),
                "output": [["type": "message", "role": "assistant", "status": "completed",
                            "content": [["type": "output_text", "text": String(decoding: data, as: UTF8.self)]]]]
            ]
            return (try JSONSerialization.data(withJSONObject: envelope),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let group = try await parser.parse(source: source(text), accounts: accounts ?? [bank, transit],
            modelID: "gpt-5.4-mini", preferences: preferences)
        #expect(requests == 1)
        #expect(group.requiresUserApproval)
        return group
    }

    @Test func schoolBoonLayReturnTripRetainsOneTotalAndTransportCardSuggestion() async throws {
        let text = "今天从学校往返Boon Lay，总共花了3块钱。"
        let group = try await parse(text, rows: [row(text, description: "学校至 Boon Lay 往返交通",
            actual: "-3.00", account: transit.id)]) { request in
            let payload = try requestPayload(request)
            let accounts = try #require(payload["accounts"] as? [JSON])
            #expect(accounts.count == 2)
            #expect(accounts.map { $0["type"] as? String } == ["bank", "transportCard"])
        }
        #expect(group.candidates.count == 1)
        let candidate = try #require(group.candidates.first)
        #expect(candidate.transactionDescription == "学校 ⇄ Boon Lay")
        #expect(candidate.actualAmountCents == -300)
        #expect(candidate.category == .transport)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: transit.id, deltaCents: -300)])
        #expect(candidate.validationStatus == .awaitingConfirmation)
    }

    @Test func retailCardPaymentAndRoommateElectronicTransferRemainTwoIndependentCandidates() async throws {
        let drink = "今天刷卡买饮料花了一块二"
        let transfer = "然后帮舍友给别人转了10块钱"
        let group = try await parse(drink + "，" + transfer + "。", rows: [
            row(drink, actual: "-1.20", category: "drinksAndSnacks", account: bank.id),
            row(transfer, actual: "0", category: nil, type: "nonPersonalPayment", account: bank.id, delta: "-10.00")
        ])
        #expect(group.candidates.count == 2)
        #expect(Set(group.candidates.map(\.id)).count == 2)
        // 提示词 1.0 (2026-12-06, 用户确认): paying for someone else is filled
        // as 资金往来 that only moves the account.
        #expect(group.candidates.map(\.actualAmountCents) == [-120, 0])
        #expect(group.candidates.map(\.type) == [.personalExpense, .nonPersonalPayment])
        #expect(group.candidates.map(\.category) == [.drinksAndSnacks, nil])
        #expect(group.candidates.map(\.movements) == [
            [ParsedAccountMovement(accountID: bank.id, deltaCents: -120)],
            [ParsedAccountMovement(accountID: bank.id, deltaCents: -1_000)]
        ])
        #expect(group.candidates.allSatisfy { $0.ambiguities.isEmpty })
    }

    @Test func explicitDBSBusPaymentIsRetainedDespiteStrongerTransportCardHabit() async throws {
        let text = "今天坐公交花了2块，但我是用DBS银行卡刷的。"
        let group = try await parse(text, rows: [row(text, actual: "-2.00", account: bank.id)],
            preferences: [preference(account: transit)]) { request in
                let payload = try requestPayload(request)
                #expect(payload["originalText"] as? String == text)
                let habits = try #require(payload["paymentPreferences"] as? [JSON])
                #expect(habits.first?["accountID"] as? String == transit.id.uuidString)
            }
        #expect(group.candidates[0].movements == [ParsedAccountMovement(accountID: bank.id, deltaCents: -200)])
        #expect(group.candidates[0].category == .transport)
    }

    // 3.0: 人民币支付 is gone; the amount stays in CNY, decided by code from
    // the quoted word, with no account unless one was said.
    @Test func explicitRMBMealHasNoSGDMovementDespiteBankPreference() async throws {
        let text = "今天用人民币买午饭，30块。"
        let group = try await parse(text, rows: [row(text, actual: "-30.00", category: "meal",
                                                     currency: "CNY", currencyText: "人民币")],
            preferences: [preference(account: bank, category: .meal)])
        #expect(group.candidates[0].actualAmountCents == -3_000)
        #expect(group.candidates[0].currency == "CNY")
        #expect(group.candidates[0].paymentMethod == nil)
        #expect(group.candidates[0].movements.isEmpty)
    }

    @Test func multipleBanksCanSuggestRelevantNonFirstAccountWithoutAutomaticApproval() async throws {
        let text = "今天刷卡买饮料花了两块。"
        let group = try await parse(text, rows: [row(text, actual: "-2", category: "drinksAndSnacks", account: otherBank.id)],
            accounts: [bank, otherBank, transit],
            preferences: [preference(account: otherBank, category: .drinksAndSnacks)])
        #expect(group.candidates[0].movements.first?.accountID == otherBank.id)
        #expect(group.candidates[0].validationStatus == .awaitingConfirmation)
        #expect(group.requiresUserApproval)
    }

    @Test func explicitNamedBankOverridesOtherBankHabitWithoutLocalReassignment() async throws {
        let text = "这次用DBS买饮料2块，不用平时的OCBC。"
        let group = try await parse(text, rows: [row(text, actual: "-2", category: "drinksAndSnacks", account: bank.id)],
            accounts: [otherBank, bank],
            preferences: [preference(account: otherBank, category: .drinksAndSnacks)])
        #expect(group.candidates[0].movements.first?.accountID == bank.id)
    }

    @Test func optionalAccountCanRemainUnspecifiedWhenEvidenceIsInsufficient() async throws {
        let text = "花了2块吃饭，支付来源没记录，也没有可确定的线索。"
        let group = try await parse(text, rows: [row(text, actual: "-2", category: "meal")],
            accounts: [bank, otherBank, transit])
        #expect(group.candidates[0].movements.isEmpty)
        #expect(group.candidates[0].paymentMethod == nil)
        #expect(group.candidates[0].ambiguities.isEmpty)
    }

    // Since 2.3 an invalid account no longer fails the whole group: it is
    // cleared (never used) and flagged, and the valid candidate is kept.
    @Test func inferredForeignAccountAndDuplicateMovementsAreClearedAndFlagged() async throws {
        let text = "坐车3块，喝饮料2块。"
        var duplicate = row(text, actual: "-2", category: "drinksAndSnacks", account: bank.id)
        duplicate["movements"] = [
            ["accountID": bank.id.uuidString, "deltaAmount": "-2"],
            ["accountID": bank.id.uuidString, "deltaAmount": "-2"]
        ]
        let foreign = UUID()
        for invalid in [row(text, actual: "-2", category: "drinksAndSnacks", account: foreign), duplicate] {
            let group = try await parse(text, rows: [row(text, actual: "-3", account: transit.id), invalid])
            #expect(group.candidates.count == 2)
            #expect(group.candidates[0].movements.map(\.accountID) == [transit.id])
            let flagged = group.candidates[1]
            #expect(!flagged.movements.contains { $0.accountID == foreign })
            #expect(flagged.movements.filter { $0.accountID == bank.id }.count <= 1)
            // 提示词 1.0 (2026-12-06, 用户确认): the candidate is kept with its
            // amount; an account that cannot be used ends as 未指定, never guessed.
            #expect(flagged.actualAmountCents == -200)
            #expect(flagged.movements.allSatisfy { $0.accountID == nil || $0.accountID == bank.id })
        }
    }

    // 3.0: a stray "rmb" from the model is never kept; the account it named
    // stays, and the quoted word decides the currency.
    @Test func RMBWithInferredSGDMovementIsFlaggedNotKeptAsRMB() async throws {
        let text = "今天用人民币买午饭，30块，刷的DBS。"
        let invalid = row(text, actual: "-30", category: "meal", account: bank.id, rmb: true,
                          currency: "CNY", currencyText: "人民币")
        let group = try await parse(text, rows: [invalid], preferences: [preference(account: bank, category: .meal)])
        let candidate = try #require(group.candidates.first)
        #expect(candidate.paymentMethod == .sgdAccount && candidate.currency == "CNY")
        #expect(candidate.movements.first?.accountID == bank.id)
    }

    @Test func aliasesAreBoundedDeduplicatedMetadataWithoutChangingStoredAccounts() throws {
        let exact = String(repeating: "x", count: 256)
        let aliases = [" ", "  学生卡  ", "DBS", "dbs", String(repeating: "中", count: 86), exact]
            + (0..<20).map { "别名\($0)" }
        let stored = SGDAccount(name: "Concession Card", type: .transportCard, aliases: aliases,
                                initialBalanceCents: 5_800)
        let projected = ParsingAccount(stored)
        #expect(projected.aliases.count == 12)
        #expect(Array(projected.aliases.prefix(3)) == ["学生卡", "DBS", exact])
        #expect(projected.aliases.allSatisfy { !$0.isEmpty && $0.utf8.count <= 256 })
        #expect(stored.aliases == aliases)
        #expect(stored.initialBalanceCents == 5_800)
        try ParsingContract.validateInput(source: source("坐公交2块"), accounts: [projected])
    }

    @Test func requestsContainOnlyBoundedCurrentPreferenceMetadataAndUsefulAliases() throws {
        let renamed = ParsingAccount(id: bank.id, name: "DBS 新名称", type: .bank, aliases: ["旧称"])
        let missing = ParsingAccount(id: UUID(), name: "已删除", type: .bank)
        let wrongType = ParsingAccount(id: bank.id, name: "旧类型", type: .cash)
        let invalid = [preference(account: missing), preference(account: wrongType),
                       preference(account: bank, corrected: -1), preference(account: bank, score: 0),
                       preference(account: bank, direction: "sideways")]
        let body = try ParsingContract.requestBody(source: source("今天买午饭5块"), accounts: [renamed],
            modelID: "gpt-5.4-mini", preferences: invalid + Array(repeating: preference(account: bank), count: 30))
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpBody = body
        let payload = try requestPayload(request)
        let habits = try #require(payload["paymentPreferences"] as? [JSON])
        #expect(habits.count == 24)
        for habit in habits {
            #expect(Set(habit.keys) == ["transactionType", "category", "accountID", "accountType", "direction",
                                       "correctedCount", "approvedCount", "score"])
            #expect(habit["accountID"] as? String == bank.id.uuidString)
            #expect(habit["accountType"] as? String == "bank")
        }
        let accounts = try #require(payload["accounts"] as? [JSON])
        #expect(accounts.first?["name"] as? String == "DBS 新名称")
        #expect(accounts.first?["aliases"] as? [String] == ["旧称"])
        let guidance = try #require(payload["accountTypeGuidance"] as? [String: String])
        #expect(Set(guidance.keys) == ["bank", "cash", "transportCard", "other"])
        #expect(guidance["bank"]?.contains("电子转账") == true)
        #expect(guidance["transportCard"]?.contains("优惠交通卡") == true)
    }

    @Test func noPreferenceArgumentSendsNoPersonalHabitEvidence() throws {
        let body = try ParsingContract.requestBody(source: source("坐公交2块"), accounts: [bank, transit],
            modelID: "gpt-5.4-mini")
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpBody = body
        #expect((try requestPayload(request)["paymentPreferences"] as? [JSON])?.isEmpty == true)
    }

    @Test func promptRequiresSemanticSuggestionsAndExplicitOverridesWithoutFirstAccountFallback() {
        let prompt = ParsingContract.instructions
        #expect(prompt.contains("本次明确的账户/支付方式"))
        #expect(prompt.contains("显式信息永远覆盖习惯"))
        #expect(prompt.contains("不能只选列表第一项或随机选"))
        #expect(prompt.contains("3元是往返总价"))
        #expect(prompt.contains("不能假设发生了偿还或已结清"))
        #expect(prompt.contains("不能靠固定关键词触发表"))
        #expect(prompt.contains("所有候选必须等用户明确批准"))
        #expect(!prompt.contains("不管账户有几个都不默认分配"))
        #expect(!prompt.contains("多个可能银行又没说明具体账户时 accountID=null"))
    }
}

@MainActor
private final class AccountInferenceTestKeyStore: APIKeyStore {
    private var key: String? = UUID().uuidString + UUID().uuidString

    func containsKey() throws -> Bool { key != nil }
    func readKey() throws -> String? { key }
    func saveKey(_ key: String) throws { self.key = key }
    func deleteKey() throws { key = nil }
}
