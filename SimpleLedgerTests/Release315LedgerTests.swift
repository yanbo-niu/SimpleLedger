import Foundation
import Testing
@testable import SimpleLedger

/// v3.15 账本页：卡片上写什么、日期范围、分类顺序。
@MainActor
struct Release315LedgerTests {
    private let dbs = UUID(), card = UUID()
    private var names: [UUID: String] { [dbs: "DBS", card: "EZ-Link"] }

    private func record(_ type: TransactionType, _ actual: Int64, _ movements: [(UUID, Int64)], currency: String = "SGD",
                        cross: UUID? = nil, category: TransactionCategory? = nil) throws -> LedgerCardText {
        let record = LedgerTransaction(transactionDate: .now, type: type, category: category, transactionDescription: "记录",
                                       merchantOrLocation: "食堂",
                                       amountCents: max(abs(actual), movements.first.map { abs($0.1) } ?? 0), originalInput: "")
        record.setCurrencyCode(currency)
        try record.setFinancials(TransactionFinancials(
            actualAmountCents: actual, movements: movements.map { AccountMovement(accountID: $0.0, deltaCents: $0.1) },
            paymentMethod: .sgdAccount, crossCurrencyAccountID: cross), state: .approved)
        return LedgerCardText(record, names: names, currencies: [dbs: "SGD", card: "SGD"])
    }

    @Test func whatTheAccountLostStandsUnderTheAmountOnlyWhenItDiffers() throws {
        let plain = try record(.personalExpense, -950, [(dbs, -950)], category: .meal)
        #expect(plain.details == "正餐，食堂，DBS" && plain.number == "9.50" && plain.tone == .spending && plain.notes.isEmpty)
        let advance = try record(.nonPersonalPayment, 0, [(dbs, -1_200)])
        #expect(advance.tone == .none && advance.number == "0.00" && advance.notes == [.init(text: "DBS 减少 SGD 12.00")])
        #expect(advance.details.hasSuffix("DBS"))
        let transfer = try record(.internalTransfer, 0, [(dbs, -5_000), (card, 5_000)])
        #expect(transfer.notes.map(\.text) == ["DBS 减少 SGD 50.00", "EZ-Link 增加 SGD 50.00"])
        let charged = try record(.personalExpense, -10_000, [(dbs, -13_500)], currency: "USD", cross: dbs, category: .subscriptions)
        #expect(charged.currency == "USD" && charged.number == "100.00" && charged.notes == [.init(text: "DBS 减少 SGD 135.00")])
        #expect(charged.details == "订阅服务，食堂，DBS")
        let waiting = try record(.personalExpense, -10_000, [], currency: "USD", cross: dbs, category: .subscriptions)
        #expect(waiting.notes == [.init(text: "实际扣款未补充", isMissing: true)])
        #expect(waiting.details == "订阅服务，食堂，DBS")
    }

    @Test func rangesAreWrittenAsShortAsTheyCanBe() {
        func text(_ from: String, _ to: String) -> String {
            func day(_ text: String) -> Date {
                let parts = text.split(separator: "-").compactMap { Int($0) }
                return LedgerTransaction.transactionCalendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
            }
            return LedgerPresentation.rangeText(try! FinancialSummaryCalendar.customInterval(startDate: day(from), endDate: day(to)))
        }
        #expect(text("2026-12-27", "2026-12-27") == "12月27日")
        #expect(text("2026-12-01", "2026-12-31") == "12月1日 至 31日")
        #expect(text("2026-01-01", "2026-12-31") == "1月1日 至 12月31日")
        #expect(text("2026-12-20", "2027-01-02") == "2026年12月20日 至 2027年1月2日")
    }

    @Test func theLargestCategoryComesFirst() {
        let totals = [FinancialCategoryTotal(category: .meal, amountCents: 950), .init(category: .drinksAndSnacks, amountCents: 300),
                      .init(category: .transport, amountCents: 1_550), .init(category: .groceries, amountCents: 300)]
        #expect(LedgerBetaSections.largestFirst(totals).map(\.category) == [.transport, .meal, .drinksAndSnacks, .groceries])
    }
}
