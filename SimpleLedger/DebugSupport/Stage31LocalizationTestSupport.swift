#if DEBUG
import Foundation
import SwiftData

/// 英文本地化 阶段 5: sample accounts, records and memos for the English UI
/// test and the localization screenshots. Seeds the isolated Stage14 UI-test
/// store once, through the app's own savers; never touches the user's store.
enum Stage31LocalizationTestSupport {
    struct SeedFailure: Error {}

    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-stage31-l10n-sample")
    }

    @MainActor
    static func seed(in container: ModelContainer) throws {
        guard isEnabled,
              let url = container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url,
              url.path.contains("Stage14UITests"),
              try ModelContext(container).fetchCount(FetchDescriptor<SGDAccount>()) == 0 else { return }
        let bank = try account("DBS", .bank, ["SGD": "1226", "JPY": "5000"], in: container)
        let cash = try account("Wallet", .cash, ["SGD": "80"], in: container)
        let calendar = LedgerTransaction.transactionCalendar
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        func line(_ group: AccountGroupSnapshot, _ code: String) -> UUID? {
            group.lines.first { $0.currency == code }?.id
        }
        try record("12.50", "Chicken rice", .meal, line(bank, "SGD"), date: today, in: container)
        try record("4.80", "Kopi", .drinksAndSnacks, line(cash, "SGD"), date: today, in: container)
        try record("1480", "Ramen", .meal, line(bank, "JPY"), currency: "JPY", date: yesterday, in: container)
        // A foreign card spend: the actual charge waits (待补充).
        try record("45", "Night market", .shopping, line(bank, "SGD"), currency: "MYR",
                   cardCharge: true, date: yesterday, in: container)
        try record("2000", "Tutoring", .partTimeIncome, line(bank, "SGD"), type: .personalIncome,
                   date: yesterday, in: container)

        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.insert(RawEntry(originalText: "lunch 9.5 DBS, coffee 3 cash", createdAt: .now))
        context.insert(RawEntry(originalText: "Grab to school 15.5", createdAt: .now.addingTimeInterval(-60)))
        context.insert(RawEntry(originalText: "taxi 18", createdAt: .now.addingTimeInterval(-3_600),
                                status: .failed, errorMessage: ParsingError.timedOut.storedMessage))
        try context.save()
    }

    @MainActor
    private static func account(_ name: String, _ type: SGDAccountType, _ balances: [String: String],
                                in container: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in balances.keys.sorted() where code != "SGD" { draft.addLine(code) }
        for line in draft.lines { draft.setBalanceText(balances[line.currency] ?? "0", for: line.id) }
        guard let id = try AccountSaver().save(draft, in: container),
              let group = try AccountStore.groups(in: container).first(where: { $0.id == id }) else {
            throw SeedFailure()
        }
        return group
    }

    @MainActor
    private static func record(_ amount: String, _ description: String, _ category: TransactionCategory,
                               _ line: UUID?, type: TransactionType = .personalExpense, currency: String = "SGD",
                               cardCharge: Bool = false, date: Date, in container: ModelContainer) throws {
        var draft = ManualTransactionDraft()
        draft.type = type
        draft.category = category
        draft.amountText = amount
        draft.currency = currency
        draft.description = description
        draft.date = date
        if let line { draft.accountSelection = cardCharge ? .cardCharge(line) : .account(line) }
        _ = try ManualTransactionSaver().save(draft, in: container)
    }
}
#endif
