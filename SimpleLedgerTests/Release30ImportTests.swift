import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 6: CSV import of the 3.0 export format. The whole file or
/// nothing; imported records are history (totals yes, balances never).
@MainActor
struct Release30ImportTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    @discardableResult
    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in lines.keys.sorted() where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    /// A 3.0 file built from the shared columns; `rows` give only the cells
    /// that are not empty.
    private func file(_ rows: [[LedgerCSVColumn: String]], header: [String]? = nil) -> Data {
        func cell(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var text = "\u{FEFF}" + (header ?? LedgerCSVFormat.headers).map(cell).joined(separator: ",") + "\r\n"
        for row in rows {
            text += LedgerCSVColumn.allCases.map { cell(row[$0] ?? "") }.joined(separator: ",") + "\r\n"
        }
        return Data(text.utf8)
    }

    private func spend(_ amount: String, _ currency: String = "SGD", date: String = "2026-03-02",
                       account: String? = nil, change: String? = nil) -> [LedgerCSVColumn: String] {
        var row: [LedgerCSVColumn: String] = [.date: date, .kind: "支出", .category: "正餐", .description: "午饭",
                                              .actual: amount, .currency: currency, .location: "新加坡"]
        if let account {
            row[.account1] = account
            row[.account1Currency] = currency
            row[.account1Change] = change ?? amount
        }
        return row
    }

    private func balances(_ store: ModelContainer) throws -> [UUID: Int64] {
        try FinancialLedgerReader.load(in: store).balances
    }

    @Test func anExportedFileComesBackAsHistoryWithoutMovingBalances() throws {
        let source = try container()
        let card = try account("DBS", .bank, ["SGD": "500"], in: source)
        var lunch = ManualTransactionDraft()
        lunch.amountText = "12.50"
        lunch.description = "午饭, \"好吃\""
        lunch.accountSelection = .account(card.lines[0].id)
        _ = try #require(try ManualTransactionSaver().save(lunch, in: source))
        var pay = ManualTransactionDraft()
        pay.type = .personalIncome
        pay.category = .partTimeIncome
        pay.amountText = "2000"
        pay.description = "工资"
        pay.accountSelection = .account(card.lines[0].id)
        _ = try #require(try ManualTransactionSaver().save(pay, in: source))
        let exported = try LedgerCSVExporter.generate(in: source, startDate: .now, endDate: .now).data

        let target = try container()
        let targetCard = try account("DBS", .bank, ["SGD": "100"], in: target)
        let before = try balances(target)
        let preview = try LedgerCSVImporter.preview(exported, in: target)
        #expect(preview.rowCount == 2)
        #expect(preview.expenses.map(\.currency) == ["SGD"] && preview.expenses.map(\.cents) == [1_250])
        #expect(preview.incomes.map(\.cents) == [200_000])
        #expect(try ModelContext(target).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)

        let result = try LedgerCSVImporter.commit(exported, expectedCount: 2, in: target)
        #expect(result.count == 2)
        #expect(try balances(target) == before && before[targetCard.lines[0].id] == 10_000)
        let rows = try ModelContext(target).fetch(FetchDescriptor<LedgerTransaction>())
        #expect(rows.count == 2 && Set(rows.compactMap(\.importBatchID)).count == 1)
        #expect(rows.contains { $0.transactionDescription == "午饭, \"好吃\"" })
        #expect(rows.allSatisfy { !$0.isAwaitingAmount && $0.crossCurrencySlot == nil })
        let month = FinancialSummaryCalendar.interval(for: .month, containing: .now)
        let summary = try FinancialSummaryReader.loadAll(in: target, interval: month)
        #expect(summary.summary(for: "SGD")?.expenseCents == 1_250)
        #expect(summary.summary(for: "SGD")?.incomeCents == 200_000)
    }

    @Test func editingOrDeletingAnImportedRecordStillLeavesBalancesAlone() throws {
        let store = try container()
        let cash = try account("现金", .cash, ["SGD": "20"], in: store)
        try LedgerCSVImporter.commit(file([spend("-50.00", account: "现金")]), expectedCount: 1, in: store)
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(try balances(store)[cash.lines[0].id] == 2_000) // spending 50 from 20 is history only
        var edit = ManualTransactionDraft(transaction: row)
        edit.amountText = "80"
        #expect(try TransactionEditor().update(id: row.id, draft: edit, in: store))
        #expect(try balances(store)[cash.lines[0].id] == 2_000)
        #expect(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first?.importBatchID != nil)
        #expect(try TransactionEditor().delete(id: row.id, in: store))
        #expect(try balances(store)[cash.lines[0].id] == 2_000)
    }

    @Test func formatProblemsListEveryLineAndNothingIsWritten() throws {
        let store = try container()
        var rows = (1...12).map { _ in spend("-5.00") }
        rows[0][.date] = "2026/3/2"
        rows[1][.actual] = "五块"
        rows[2][.currency] = "USD"
        rows[3][.kind] = "花钱"
        rows[4][.actual] = "5.00"
        do {
            _ = try LedgerCSVImporter.preview(file(rows), in: store)
            Issue.record("expected format problems")
        } catch let LedgerCSVImportFailure.format(issues) {
            #expect(issues.map(\.line) == [2, 3, 4, 5, 6])
            #expect(issues[0].reason.contains("2026-11-20"))
            #expect(issues[2].reason.contains("USD"))
        }
        #expect(throws: LedgerCSVImportFailure.self) {
            _ = try LedgerCSVImporter.preview(file([spend("-5.00")], header: ["日期", "金额"]), in: store)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func unknownAccountsAreAllListedOnce() throws {
        let store = try container()
        try account("DBS", .bank, ["SGD": "0"], in: store)
        let data = file([spend("-5.00", account: "招商银行"), spend("-6.00", account: "DBS"),
                         spend("-7.00", account: "东京地铁卡"), spend("-8.00", account: "招商银行")])
        #expect(throws: LedgerCSVImportFailure.accounts(["招商银行", "东京地铁卡"])) {
            _ = try LedgerCSVImporter.preview(data, in: store)
        }
    }

    @Test func aMissingCurrencyIsAddedWithZeroBalanceInTheSameSave() throws {
        let store = try container()
        let cash = try account("现金", .cash, ["SGD": "20"], in: store)
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        let data = file([spend("-1500.00", "JPY", account: "现金"), spend("-300.00", "TWD", account: "DBS")])
        try LedgerCSVImporter.commit(data, expectedCount: 2, in: store)
        let groups = try AccountStore.groups(in: store)
        let cashLines = try #require(groups.first { $0.id == cash.id }?.lines)
        let cardGroup = try #require(groups.first { $0.id == card.id })
        #expect(cashLines.map(\.currency) == ["SGD", "JPY"] && cashLines.allSatisfy { $0.id == cashLines[0].id || $0.initialBalanceCents == 0 })
        #expect(cardGroup.lines.map(\.currency).contains("TWD") && cardGroup.primaryCurrency == "SGD")
        let yen = try #require(cashLines.first { $0.currency == "JPY" }?.id)
        #expect((try balances(store)[yen] ?? 0) == 0)
    }

    @Test func exchangesNeedBothEndsAndTheConfirmedFileMustNotChange() throws {
        let store = try container()
        try account("DBS", .bank, ["SGD": "100"], in: store)
        try account("现金", .cash, ["SGD": "0"], in: store)
        let exchange: [LedgerCSVColumn: String] = [
            .date: "2026-03-02", .kind: "资金往来", .purpose: "兑换／转账", .description: "换日元",
            .actual: "0.00", .currency: "SGD", .location: "新加坡",
            .fromAccount: "DBS", .fromAmount: "170.00", .fromCurrency: "SGD",
            .toAccount: "现金", .toAmount: "", .toCurrency: "JPY"]
        #expect(throws: LedgerCSVImportFailure.self) { _ = try LedgerCSVImporter.preview(file([exchange]), in: store) }
        var filled = exchange
        filled[.toAmount] = "20000.00"
        #expect(try LedgerCSVImporter.preview(file([filled]), in: store).rowCount == 1)
        #expect(throws: LedgerCSVImportFailure.self) {
            try LedgerCSVImporter.commit(file([filled, spend("-1.00")]), expectedCount: 1, in: store)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        try LedgerCSVImporter.commit(file([filled]), expectedCount: 1, in: store)
        let row = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        let movements = try row.readFinancials().movements
        #expect(row.type == .internalTransfer && movements.count == 2)
    }

    /// 英文本地化 阶段 4: an English file (headers and words) comes back the
    /// same as a Chinese one, and a hand-written English row is read too.
    @Test func anEnglishFileImportsLikeAChineseOne() throws {
        let source = try container()
        let card = try account("DBS", .bank, ["SGD": "500"], in: source)
        var lunch = ManualTransactionDraft()
        lunch.amountText = "12.50"
        lunch.description = "Lunch"
        lunch.accountSelection = .account(card.lines[0].id)
        _ = try #require(try ManualTransactionSaver().save(lunch, in: source))
        let english = try LedgerCSVExporter.generate(in: source, startDate: .now, endDate: .now,
                                                     language: .english).data
        let text = String(decoding: english, as: UTF8.self)
        #expect(text.contains(LedgerCSVFormat.headers(.english).map { "\"\($0)\"" }.joined(separator: ",")))
        #expect(text.contains("Expense") && text.contains("Singapore"))
        #expect(!text.contains("支出") && !text.contains("新加坡"))

        let target = try container()
        try account("DBS", .bank, ["SGD": "100"], in: target)
        #expect(try LedgerCSVImporter.preview(english, in: target).expenses.map(\.cents) == [1_250])

        var row = spend("-3.00", account: "DBS")
        row[.kind] = "expense"
        row[.category] = "meals"
        row[.location] = "Singapore"
        let handWritten = file([row], header: LedgerCSVFormat.headers(.english))
        #expect(try LedgerCSVImporter.preview(handWritten, in: target).expenses.map(\.cents) == [300])
        #expect(try LedgerCSVImporter.preview(file([spend("-3.00")], header: LedgerCSVFormat.headers(.chinese)),
                                              in: target).rowCount == 1)
    }

    @Test func theEnglishPromptUsesEnglishHeadersAndWords() {
        let prompt = LedgerCSVImportPrompt.text(accountNames: ["DBS"], language: .english)
        #expect(prompt.contains(LedgerCSVFormat.headers(.english).joined(separator: ",")))
        #expect(prompt.contains("Meals") && prompt.contains("Singapore") && prompt.contains("Unclear rows"))
    }

    @Test func thePromptIsBuiltFromTheTablesAndAccounts() {
        let prompt = LedgerCSVImportPrompt.text(accountNames: ["DBS", "现金"])
        #expect(prompt.contains(LedgerCSVFormat.headers.joined(separator: ",")))
        for code in CurrencyTable.all.map(\.code) { #expect(prompt.contains(code)) }
        for place in LocationTable.all.map(\.name) { #expect(prompt.contains(place)) }
        #expect(prompt.contains("“DBS”、“现金”") && prompt.contains("不确定的行"))
        #expect(prompt.contains(TransactionCategory.meal.displayName))
    }
}
