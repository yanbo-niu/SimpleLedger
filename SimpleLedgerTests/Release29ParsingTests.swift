import Foundation
import Testing
@testable import SimpleLedger

/// 2.9: amounts are what was actually paid/received, "X减Y" is an account
/// outflow, refund/cashback only when stated, and clear entries need no
/// follow-up. AI responses are fixed mock JSON: these prove the prompt rules
/// and the local post-processing, not the live model's real accuracy.
@MainActor
struct Release29ParsingTests {
    private let cash = ParsingAccount(id: UUID(), name: "现金", type: .cash)
    private let bank = ParsingAccount(id: UUID(), name: "DBS", type: .bank)
    private let created = Date(timeIntervalSince1970: 1_794_960_000)

    private func row(_ text: String, type: String?, category: String?, actual: String?,
                     account: ParsingAccount?, delta: String? = nil, description: String = "消费") -> [String: Any] {
        ["transactionDate": "2026-11-18", "type": type ?? NSNull(), "category": category ?? NSNull(),
         "description": description, "actualAmount": actual ?? NSNull(), "amountBasis": "sgd",
         "paymentMethod": account == nil ? NSNull() : "sgdAccount",
         "movements": account.map { [["accountID": $0.id.uuidString, "deltaAmount": (delta ?? actual).map { $0 as Any } ?? NSNull()] as [String: Any]] } ?? [],
         "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": text,
         "ambiguities": [String]()]
    }

    private func decode(_ text: String, _ rows: [[String: Any]]) throws -> ParsedCandidateGroup {
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: created)
        return try ParsingCandidateValidator.decode(data, source: source, accounts: [cash, bank])
    }

    /// One complete candidate that needs nothing from the user and passes
    /// the same final checks as tapping "确认入账".
    private func expectComplete(_ group: ParsedCandidateGroup, text: String) throws -> ParsedTransactionCandidate {
        #expect(group.candidates.count == 1)
        #expect(group.validationStatus == .awaitingConfirmation)
        let candidate = try #require(group.candidates.first)
        #expect(candidate.ambiguities.isEmpty, "\(candidate.ambiguities)")
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: created)
        let checked = try CandidateReviewValidation.validate(candidate, source: source,
                                                             accountIDs: [cash.id, bank.id])
        #expect(checked.ambiguities.isEmpty, "\(checked.ambiguities)")
        _ = try CandidateReviewValidation.financials(checked)
        return candidate
    }

    // MARK: Prompt rules

    @Test func promptPutsUserSpeakingRulesFirst() {
        let prompt = ParsingContract.instructions
        let rules = try! #require(prompt.range(of: "【最高优先级"))
        // The rules come before every other rule body (e.g. refund rules).
        #expect(rules.lowerBound < prompt.range(of: "退款、押金退回和返现都按普通正向个人收支")!.lowerBound)
        for text in ["永远是实际付出或实际收到的钱", "不要把任何金额理解成原价、优惠金额、抵扣额或优惠券面值",
                     "“X减Y”", "不是减价、减免或满减，也不是余额调整", "“X加Y”",
                     "只有原文明确出现“返现”“退款”“退押金”", "未指定账户本身不是歧义",
                     "category 不要留空", "不要为同一事件生成多个备选候选", "只在 ambiguities 里问缺的那一项"] {
            #expect(prompt.contains(text), "\(text)")
        }
        for example in ["今天中午我吃蛋包饭，现金减5.8", "奶茶 银行卡减12，用了券，这是优惠完的价格",
                        "打车 银行卡余额减18.5", "买水 现金减2.3", "朋友还我50 现金加50", "信用卡返现3块"] {
            #expect(prompt.contains(example), "\(example)")
        }
        // Balance adjustment now needs explicit adjustment wording.
        #expect(prompt.contains("只有原文明确说“调整”“校正”“对账”"))
        // Same rules reach DeepSeek / Claude.
        #expect(ParsingContract.promptOnlyInstructions.contains("【最高优先级"))
    }

    @Test func refundCategoryHintsAreLimitedToExplicitWords() {
        for category in [TransactionCategory.depositRefund, .cardCashback, .otherRefund] {
            #expect(category.aiHint.hasPrefix("仅原文明确说"), "\(category)")
        }
        #expect(!TransactionCategory.otherIncome.aiHint.contains("平台返现"))
        // BCRS deposit refunds keep their rule.
        #expect(ParsingContract.instructions.contains("category=depositRefund"))
        #expect(TransactionCategory.depositRefund.aiHint.contains("BCRS"))
    }

    // MARK: Acceptance cases (mock responses)

    @Test func cashLunchIsOneCompleteMealExpense() throws {
        let text = "今天中午我吃蛋包饭，现金减5.8"
        let group = try decode(text, [row(text, type: "personalExpense", category: "meal", actual: "-5.80",
                                          account: cash, description: "蛋包饭")])
        let c = try expectComplete(group, text: text)
        #expect(c.type == .personalExpense && c.actualAmountCents == -580 && c.category == .meal)
        #expect(c.paymentMethod == .sgdAccount && c.movements == [ParsedAccountMovement(accountID: cash.id, deltaCents: -580)])
    }

    @Test func discountedMilkTeaKeepsPaidAmountWithoutCouponContent() throws {
        let text = "奶茶 银行卡减12，用了券，这是优惠完的价格"
        let group = try decode(text, [row(text, type: "personalExpense", category: "drinksAndSnacks",
                                          actual: "-12", account: bank, description: "奶茶")])
        let c = try expectComplete(group, text: text)
        #expect(c.actualAmountCents == -1200 && c.movements.first?.deltaCents == -1200)
        #expect(c.movements.first?.accountID == bank.id)
        let shown = [c.transactionDescription, c.notes ?? "", c.merchantOrLocation ?? ""].joined()
        for word in ["券", "优惠", "折扣", "返现"] { #expect(!shown.contains(word)) }
        #expect(c.category != .cardCashback && c.category != .otherRefund)
    }

    @Test func taxiFromBankBalanceIsTransportExpenseNotAdjustment() throws {
        let text = "打车 银行卡余额减18.5"
        let group = try decode(text, [row(text, type: "personalExpense", category: "transport",
                                          actual: "-18.5", account: bank, description: "打车")])
        let c = try expectComplete(group, text: text)
        #expect(c.type == .personalExpense && c.category == .transport)
        #expect(c.actualAmountCents == -1850 && c.movements.first?.deltaCents == -1850)
    }

    @Test func waterFromCashNeedsNothingEvenWhenCategoryOmitted() throws {
        let text = "买水 现金减2.3"
        // The model gave the category.
        let given = try decode(text, [row(text, type: "personalExpense", category: "drinksAndSnacks",
                                          actual: "-2.30", account: cash, description: "水")])
        #expect(try expectComplete(given, text: text).actualAmountCents == -230)
        // The model left category null: falls back to 其他, still no follow-up.
        let omitted = try decode(text, [row(text, type: "personalExpense", category: nil,
                                            actual: "-2.30", account: cash, description: "水")])
        let c = try expectComplete(omitted, text: text)
        #expect(c.category == .otherExpense && c.movements.first?.accountID == cash.id)
    }

    @Test func friendRepaymentToCashIsCashInflowWithoutPersonalIncome() throws {
        // User decision for 2.9 (option 1B): friend repaying stays 资金往来.
        let text = "朋友还我50 现金加50"
        let group = try decode(text, [row(text, type: "nonPersonalPayment", category: nil, actual: "0",
                                          account: cash, delta: "50", description: "朋友还款")])
        let c = try expectComplete(group, text: text)
        #expect(c.type == .nonPersonalPayment && c.actualAmountCents == 0 && c.category == nil)
        #expect(c.movements == [ParsedAccountMovement(accountID: cash.id, deltaCents: 5000)])
    }

    @Test func explicitCardCashbackIsCashbackIncome() throws {
        let text = "信用卡返现3块"
        let group = try decode(text, [row(text, type: "personalIncome", category: "cardCashback",
                                          actual: "3", account: nil, description: "信用卡返现")])
        let c = try expectComplete(group, text: text)
        #expect(c.type == .personalIncome && c.category == .cardCashback && c.actualAmountCents == 300)
        #expect(c.paymentMethod == nil && c.movements.isEmpty)
    }

    @Test func omittedIncomeCategoryFallsBackButContradictionStillAsks() throws {
        let text = "家里转我500"
        let omitted = try decode(text, [row(text, type: "personalIncome", category: nil, actual: "500",
                                            account: bank, description: "家里转账")])
        #expect(try expectComplete(omitted, text: text).category == .otherIncome)
        // A wrong-direction category is still a real contradiction to check.
        let wrong = try decode(text, [row(text, type: "personalIncome", category: "meal", actual: "500",
                                          account: bank, description: "家里转账")])
        #expect(wrong.candidates[0].category == nil)
        #expect(wrong.candidates[0].ambiguities.contains("请确认个人收支分类。"))
    }

    @Test func paraphrasedExcerptAloneNoLongerAsksForReview() throws {
        let text = "今天中午我吃蛋包饭，现金减5.8"
        let group = try decode(text, [row("中午蛋包饭现金5.8", type: "personalExpense", category: "meal",
                                          actual: "-5.8", account: cash, description: "蛋包饭")])
        let c = try expectComplete(group, text: text)
        #expect(c.sourceExcerpt == text)
    }

    @Test func unclearAmountStillAsksOnlyForTheAmount() throws {
        let text = "午饭 现金减了五六块"
        var value = row(text, type: "personalExpense", category: "meal", actual: nil, account: cash,
                        delta: nil, description: "午饭")
        value["amountBasis"] = "unknown"
        let c = try #require(try decode(text, [value]).candidates.first)
        #expect(c.actualAmountCents == nil)
        #expect(c.ambiguities.contains("请补充明确的实际个人收支 SGD 金额。"))
        #expect(!c.ambiguities.contains("请确认个人收支分类。"))
        #expect(!c.ambiguities.contains("请明确个人收支或资金往来的性质。"))
    }
}
