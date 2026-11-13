import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 2.3: contradictory AI fields no longer fail a whole transcription, and the
/// category detail page uses the same membership rule as the ledger totals.
struct Release23ParsingTests {
    private let bank = ParsingAccount(id: UUID(), name: "DBS", type: .bank)
    private let source = RawEntrySourceSnapshot(id: UUID(), originalText: "早上咖啡2.6刷的卡，妈妈转我500",
                                                createdAt: Date(timeIntervalSince1970: 1_793_562_123))

    private func row(type: String?, category: String?, actual: String?, basis: String = "sgd",
                     method: String?, movements: [[String: Any]]) -> [String: Any] {
        ["transactionDate": "2026-11-02", "type": type ?? NSNull(), "category": category ?? NSNull(),
         "description": "咖啡", "actualAmount": actual ?? NSNull(), "amountBasis": basis,
         "paymentMethod": method ?? NSNull(), "movements": movements, "merchantOrLocation": NSNull(),
         "notes": NSNull(), "sourceExcerpt": "早上咖啡2.6刷的卡", "ambiguities": [String]()]
    }

    private func decode(_ rows: [[String: Any]]) throws -> ParsedCandidateGroup {
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        return try ParsingCandidateValidator.decode(data, source: source, accounts: [bank])
    }

    @Test func accountWithoutPaymentMethodBecomesAccountPayment() throws {
        let group = try decode([row(type: "personalExpense", category: "drinksAndSnacks", actual: "-2.60",
                                    method: nil, movements: [["accountID": bank.id.uuidString, "deltaAmount": "-2.60"]])])
        let candidate = try #require(group.candidates.first)
        #expect(candidate.paymentMethod == .sgdAccount)
        #expect(candidate.ambiguities.isEmpty)
    }

    @Test func expenseWithPositiveAmountIsSignCorrected() throws {
        let group = try decode([row(type: "personalExpense", category: "drinksAndSnacks", actual: "2.60",
                                    method: "sgdAccount", movements: [["accountID": bank.id.uuidString, "deltaAmount": "-2.60"]])])
        #expect(group.candidates.first?.actualAmountCents == -260)
    }

    @Test func incomeWithRMBAndExpenseCategoryIsKeptForReview() throws {
        let group = try decode([row(type: "personalIncome", category: "meal", actual: "500",
                                    method: "rmb", movements: [])])
        let candidate = try #require(group.candidates.first)
        #expect(candidate.paymentMethod == nil)
        #expect(candidate.category == nil)
        #expect(candidate.actualAmountCents == 50_000)
        #expect(!candidate.ambiguities.isEmpty)
    }

    @Test func unknownAccountIsClearedInsteadOfFailing() throws {
        let group = try decode([row(type: "personalExpense", category: "drinksAndSnacks", actual: "-2.60",
                                    method: "sgdAccount", movements: [["accountID": UUID().uuidString, "deltaAmount": "-2.60"]])])
        let candidate = try #require(group.candidates.first)
        #expect(candidate.movements.first?.accountID == nil)
        #expect(candidate.ambiguities.contains("请确认账户变化对应的真实 SGD 账户。"))
    }

    @Test func promptCoversBankBCRSAndIncome() {
        #expect(ParsingContract.instructions.contains("BCRS"))
        #expect(ParsingContract.instructions.contains("银行卡扣款"))
        #expect(ParsingContract.instructions.contains("scholarshipOrGrant"))
    }
}

struct Release23CategoryTests {
    @Test func categoryKeyMatchesSummaryRule() {
        #expect(FinancialSummaryEngine.categoryKey(actualAmountCents: -100, category: .meal)?.category == .meal)
        #expect(FinancialSummaryEngine.categoryKey(actualAmountCents: -100, category: .meal)?.income == false)
        // An income category on an expense is shown as 未分类, never guessed.
        #expect(FinancialSummaryEngine.categoryKey(actualAmountCents: -100, category: .otherIncome)?.category == nil)
        #expect(FinancialSummaryEngine.categoryKey(actualAmountCents: 100, category: .familyTransfer)?.income == true)
        #expect(FinancialSummaryEngine.categoryKey(actualAmountCents: 0, category: nil) == nil)
    }
}
