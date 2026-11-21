import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 2.5: three new income categories (押金退款／银行卡返现／其他退款) and the
/// readable CSV. AI responses here are fixed mock JSON: they prove the local
/// contract (validation → candidate → confirm → balance/summary/CSV), not the
/// live model's real classification accuracy.
@MainActor
struct Release25Tests {
    private let created = ISO8601DateFormatter().date(from: "2026-11-14T10:00:00+08:00")!

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func controller() -> PendingReviewController {
        PendingReviewController(store: CandidateReviewStore(
            paymentMemory: PaymentPreferenceStore(settings: PaymentHabitSettings(
                defaults: UserDefaults(suiteName: "release25-\(UUID())")!)),
            summaries: CandidateSummaryStore(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("release25-\(UUID()).json"))))
    }

    // MARK: Category list

    @Test func newIncomeCategoriesAreListedWithoutTouchingExpenses() {
        #expect(TransactionCategory.incomeCategories == [
            .familyTransfer, .partTimeIncome, .scholarshipOrGrant,
            .depositRefund, .cardCashback, .otherRefund, .otherIncome
        ])
        #expect(TransactionCategory.incomeCategories.map(\.displayName) == [
            "家庭转账", "兼职收入", "奖学金/补助", "押金退款", "银行卡返现", "其他退款", "其他收入"
        ])
        #expect(TransactionCategory.expenseCategories.count == 10)
        #expect(TransactionCategory.expenseCategories.allSatisfy { !TransactionCategory.incomeCategories.contains($0) })
        // Stored codes of existing records must never change.
        #expect(TransactionCategory(rawValue: "otherIncome") == .otherIncome)
        #expect(TransactionCategory(rawValue: "scholarshipOrGrant") == .scholarshipOrGrant)
        #expect(TransactionCategory.depositRefund.rawValue == "depositRefund")
        #expect(TransactionCategory.allCases.count == 17)
    }

    @Test func promptListsNewCategoriesAndDepositIsNotOnlyBCRS() {
        let prompt = ParsingContract.instructions
        for code in ["depositRefund", "cardCashback", "otherRefund"] { #expect(prompt.contains(code)) }
        #expect(prompt.contains("包括但不限于 BCRS"))
        #expect(prompt.contains("租房"))
        #expect(prompt.contains("category=depositRefund"))
        #expect(!prompt.contains("category=otherIncome、actual 为退回金额"))
    }

    // MARK: AI (mock) → confirm → ledger / summary / CSV

    private func aiRow(_ excerpt: String, category: String, actual: String, accountID: UUID?) -> [String: Any] {
        ["transactionDate": "2026-11-14", "type": "personalIncome", "category": category,
         "description": excerpt, "actualAmount": actual, "amountBasis": "sgd",
         "paymentMethod": accountID == nil ? NSNull() : "sgdAccount",
         "movements": accountID.map { [["accountID": $0.uuidString, "deltaAmount": actual]] } ?? [],
         "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": excerpt,
         "ambiguities": [String]()]
    }

    /// Runs one fixed AI response through the real validator, saves it as a
    /// pending group and confirms it the same way the history page does.
    @discardableResult
    private func transcribeAndConfirm(_ text: String, rows: [[String: Any]], bank: SGDAccount,
                                      in store: ModelContainer) throws -> [ParsedTransactionCandidate] {
        let source = RawEntry(originalText: text, createdAt: created, status: .needsReview)
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": [String]()])
        let parsed = try ParsingCandidateValidator.decode(data, source: RawEntrySourceSnapshot(source),
            accounts: [ParsingAccount(id: bank.id, name: bank.name, type: .bank)])
        let context = ModelContext(store)
        context.autosaveEnabled = false
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        for (index, candidate) in parsed.candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        let review = controller()
        review.load(sourceIDs: [source.id], in: store)
        #expect(review.confirm(try #require(review.group(for: source.id)), in: store))
        #expect(review.errorMessage == nil)
        return parsed.candidates
    }

    private func setUp() throws -> (ModelContainer, SGDAccount) {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "DBS", type: .bank, initialBalanceCents: 10_000)
        context.insert(bank)
        try context.save()
        return (store, bank)
    }

    private func incomeTotal(_ category: TransactionCategory, in store: ModelContainer) throws -> Int64? {
        let summary = try FinancialSummaryReader.load(in: store, startDate: created, endDate: created)
        return summary.incomeCategories.first { $0.category == category }?.amountCents
    }

    private func csvRows(_ store: ModelContainer) throws -> [String] {
        let export = try LedgerCSVExporter.generate(in: store, startDate: created, endDate: created)
        return String(decoding: export.data, as: UTF8.self).components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty }
    }

    @Test func bcrsDepositRefundBecomesIncomeAndRaisesBalance() throws {
        let (store, bank) = try setUp()
        let candidates = try transcribeAndConfirm("BCRS 退回 0.5", rows: [
            aiRow("BCRS 退回 0.5", category: "depositRefund", actual: "0.5", accountID: bank.id)
        ], bank: bank, in: store)
        let candidate = try #require(candidates.first)
        // The old 2.3 bug: BCRS left type empty and the record got stuck.
        #expect(candidate.type == .personalIncome)
        #expect(candidate.category == .depositRefund)
        #expect(candidate.actualAmountCents == 50)
        #expect(candidate.ambiguities.isEmpty)

        let money = try FinancialLedgerReader.load(in: store)
        #expect(money.balances[bank.id] == 10_050)
        #expect(money.incomeCents == 50 && money.expenseCents == 0)
        #expect(try incomeTotal(.depositRefund, in: store) == 50)
        let row = try #require(try csvRows(store).first)
        #expect(row.contains("\"收入\",\"\",\"押金退款\""))
        #expect(row.contains(",0.50,\"SGD\",\"新加坡\",\"DBS\",\"DBS\",\"SGD\",0.50,"))
    }

    @Test func rentalDepositRefundUsesTheSameCategory() throws {
        let (store, bank) = try setUp()
        let candidates = try transcribeAndConfirm("租房押金退回 1000", rows: [
            aiRow("租房押金退回 1000", category: "depositRefund", actual: "1000", accountID: bank.id)
        ], bank: bank, in: store)
        #expect(candidates.first?.category == .depositRefund)
        #expect(candidates.first?.ambiguities.isEmpty == true)
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 110_000)
        #expect(try incomeTotal(.depositRefund, in: store) == 100_000)
        #expect(try csvRows(store).first?.contains("\"押金退款\",\"租房押金退回 1000\",1000.00,") == true)
    }

    @Test func cashbackAndRefundInOneEntrySplitIntoTheirOwnCategories() throws {
        let (store, bank) = try setUp()
        try transcribeAndConfirm("信用卡返现 3.2，退款 15", rows: [
            aiRow("信用卡返现 3.2", category: "cardCashback", actual: "3.2", accountID: bank.id),
            aiRow("退款 15", category: "otherRefund", actual: "15", accountID: nil)
        ], bank: bank, in: store)
        let money = try FinancialLedgerReader.load(in: store)
        // Refund without a known account is still income but moves no balance.
        #expect(money.balances[bank.id] == 10_320)
        #expect(money.incomeCents == 1_820)
        #expect(try incomeTotal(.cardCashback, in: store) == 320)
        #expect(try incomeTotal(.otherRefund, in: store) == 1_500)
        let rows = try csvRows(store)
        #expect(rows.count == 2)
        #expect(rows.contains { $0.contains("\"银行卡返现\"") && $0.contains("\"DBS\"") })
        #expect(rows.contains { $0.contains("\"其他退款\"") && $0.contains("\"未指定账户\"") })
    }

    @Test func newCategoryOnAnExpenseIsRejectedForReview() throws {
        let bank = ParsingAccount(id: UUID(), name: "DBS", type: .bank)
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: "押金 50", createdAt: created)
        var row = aiRow("押金 50", category: "depositRefund", actual: "-50", accountID: nil)
        row["type"] = "personalExpense"
        let data = try JSONSerialization.data(withJSONObject: ["candidates": [row], "ambiguities": [String]()])
        let candidate = try #require(try ParsingCandidateValidator.decode(data, source: source, accounts: [bank]).candidates.first)
        #expect(candidate.category == nil)
    }

    // MARK: Manual entry and edit

    @Test func manualEntryAndEditAcceptNewCategories() throws {
        let (store, bank) = try setUp()
        var draft = ManualTransactionDraft()
        draft.date = created
        draft.amountText = "0.50"
        draft.description = "BCRS 退押金"
        draft.type = .personalIncome
        draft.category = .depositRefund
        draft.accountSelection = .account(bank.id)
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 10_050)
        #expect(try incomeTotal(.depositRefund, in: store) == 50)

        var edit = try LedgerReader.loadDraft(id: id, in: store)
        #expect(edit.category == .depositRefund)
        edit.category = .otherRefund
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try incomeTotal(.depositRefund, in: store) == nil)
        #expect(try incomeTotal(.otherRefund, in: store) == 50)
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 10_050)
    }
}
