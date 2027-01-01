import Foundation
import SwiftData

/// One problem line of an import file ("第 7 行：金额不是数字").
nonisolated struct LedgerCSVImportIssue: Equatable, Sendable {
    let line: Int
    let reason: String
}

/// Why a whole file was not imported.
nonisolated enum LedgerCSVImportFailure: Error, Equatable {
    /// Format problems, in line order (all of them; the page lists 10).
    case format([LedgerCSVImportIssue])
    /// Account names in the file that match no account.
    case accounts([String])
}

/// What the confirmation step shows before anything is written.
struct LedgerCSVImportPreview: Equatable {
    /// Rows that will be written.
    let rowCount: Int
    /// Rows of the file the ledger already has, written or not (3.6).
    let duplicateCount: Int
    let firstDate: Date
    let lastDate: Date
    /// Personal spending / income per currency, table order; never added up.
    let expenses: [(currency: String, cents: Int64)]
    let incomes: [(currency: String, cents: Int64)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rowCount == rhs.rowCount && lhs.duplicateCount == rhs.duplicateCount
            && lhs.firstDate == rhs.firstDate && lhs.lastDate == rhs.lastDate
            && lhs.expenses.map(\.currency) == rhs.expenses.map(\.currency)
            && lhs.expenses.map(\.cents) == rhs.expenses.map(\.cents)
            && lhs.incomes.map(\.currency) == rhs.incomes.map(\.currency)
            && lhs.incomes.map(\.cents) == rhs.incomes.map(\.cents)
    }
}

struct LedgerCSVImportResult: Equatable {
    let count: Int
    let firstDate: Date
    let lastDate: Date
}

/// 3.0 stage 6 (PROPOSAL 3.13, 用户确认): imports only the 3.0 export format
/// (`LedgerCSVFormat`). The whole file goes in or nothing does. Imported
/// records are history: they count in totals, never move a balance (also after
/// later edits), never wait for 待补充, and carry one batch ID. Rows the
/// ledger already has are counted and can be skipped (3.6). An account named in the file must exist; a currency it does
/// not hold yet is added with a 0 opening balance (用户 2026-11-21).
enum LedgerCSVImporter {
    fileprivate struct Movement {
        let account: String
        let currency: String
        let cents: Int64
    }

    fileprivate struct Row {
        let line: Int
        let date: Date
        let type: TransactionType
        let category: TransactionCategory?
        let description: String
        let actual: Int64
        let currency: String
        let location: String
        let rmb: Bool
        let movements: [Movement]
        let merchant: String?
        let notes: String?
        let settlement: SettlementStatus?
    }

    static func preview(_ data: Data, skippingDuplicates: Bool = false,
                        in container: ModelContainer) throws -> LedgerCSVImportPreview {
        let rows = try parse(data, groups: AccountStore.groups(in: container))
        let duplicates = try duplicateLines(rows, in: container)
        return try summary(skippingDuplicates ? rows.filter { !duplicates.contains($0.line) } : rows,
                           duplicateCount: duplicates.count)
    }

    /// The same day, type, content and amount. A transfer has no personal
    /// amount, so its account changes count instead. Each ledger record answers
    /// for one row: three equal coffees against two recorded leave one new.
    private struct DuplicateKey: Hashable {
        let day: Date
        let type: TransactionType
        let description: String
        let currency: String
        let actual: Int64
        let changes: [String]
    }

    private static func duplicateLines(_ rows: [Row], in container: ModelContainer) throws -> Set<Int> {
        let context = ModelContext(container)
        let currencies = Dictionary(try context.fetch(FetchDescriptor<SGDAccount>()).map { ($0.id, $0.currencyCode) },
                                    uniquingKeysWith: { first, _ in first })
        var known: [DuplicateKey: Int] = [:]
        for record in try context.fetch(FetchDescriptor<LedgerTransaction>()) {
            guard let actual = record.actualAmountCents else { continue }
            let changes = [(record.movement1AccountID, record.movement1DeltaCents),
                           (record.movement2AccountID, record.movement2DeltaCents)]
                .compactMap { id, cents in id.flatMap { id in cents.map { "\(currencies[id] ?? "") \($0)" } } }
            known[DuplicateKey(day: record.transactionDate, type: record.type,
                               description: record.transactionDescription.trimmingCharacters(in: .whitespaces),
                               currency: record.currencyCode, actual: actual,
                               changes: actual == 0 ? changes.sorted() : []), default: 0] += 1
        }
        var result: Set<Int> = []
        for row in rows {
            let key = DuplicateKey(day: row.date, type: row.type, description: row.description,
                                   currency: row.currency, actual: row.actual,
                                   changes: row.actual == 0 ? row.movements.map { "\($0.currency) \($0.cents)" }.sorted() : [])
            if let left = known[key], left > 0 {
                known[key] = left - 1
                result.insert(row.line)
            }
        }
        return result
    }

    /// Re-reads the file and writes every record in one save. `expectedCount`
    /// is the count the user confirmed; a different file is refused.
    @discardableResult
    static func commit(_ data: Data, expectedCount: Int, skippingDuplicates: Bool = false,
                       in container: ModelContainer,
                       batch: UUID = UUID()) throws -> LedgerCSVImportResult {
        let groups = try AccountStore.groups(in: container)
        var rows = try parse(data, groups: groups)
        if skippingDuplicates {
            let duplicates = try duplicateLines(rows, in: container)
            rows.removeAll { duplicates.contains($0.line) }
        }
        guard rows.count == expectedCount, !rows.isEmpty else {
            throw LedgerCSVImportFailure.format([LedgerCSVImportIssue(line: 1, reason: String(localized: "文件和确认时不一样，请重新选择文件。"))])
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let byName = Dictionary(groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var added: [String: UUID] = [:]
        func line(_ movement: Movement) throws -> UUID {
            let group = byName[movement.account]!
            if let id = group.lines.first(where: { $0.currency == movement.currency })?.id { return id }
            let key = "\(group.id.uuidString)|\(movement.currency)"
            if let id = added[key] { return id }
            // 用户 2026-11-21: add the missing currency with a 0 opening
            // balance (bank cards too), saved with the records. Transport
            // cards and "other" accounts were refused while parsing.
            let row = SGDAccount(name: group.name, type: group.type, aliases: group.aliases,
                                 currencyCode: movement.currency, groupID: group.id,
                                 primaryCurrencyCode: group.primaryCurrency)
            context.insert(row)
            added[key] = row.id
            return row.id
        }
        do {
            for row in rows {
                let movements = try row.movements.map { AccountMovement(accountID: try line($0), deltaCents: $0.cents) }
                let values = TransactionFinancials(
                    actualAmountCents: row.actual, movements: movements,
                    paymentMethod: row.rmb ? .rmb : (movements.isEmpty ? nil : .sgdAccount),
                    crossCurrencyAccountID: OutsideCurrencyTable.contains(row.currency) ? movements[0].accountID : nil)
                let signed = row.actual != 0 ? row.actual : (movements.first?.deltaCents ?? 0)
                let amount = row.type == .balanceAdjustment ? signed : (signed == .min ? .max : abs(signed))
                let transaction = LedgerTransaction(
                    transactionDate: row.date, type: row.type, category: row.category,
                    transactionDescription: row.description, merchantOrLocation: row.merchant,
                    amountCents: amount,
                    sourceAccountID: row.type == .balanceAdjustment ? nil : movements.first { $0.deltaCents < 0 }?.accountID,
                    destinationAccountID: row.type == .balanceAdjustment
                        ? movements.first?.accountID : movements.first { $0.deltaCents > 0 }?.accountID,
                    notes: row.notes, originalInput: "CSV 导入 第 \(row.line) 行", settlementStatus: row.settlement)
                try transaction.setFinancials(values, state: .approved)
                transaction.setCurrencyCode(row.currency)
                transaction.setLocationCode(row.location)
                transaction.markImported(batch: batch)
                context.insert(transaction)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        let preview = try summary(rows)
        return LedgerCSVImportResult(count: rows.count, firstDate: preview.firstDate, lastDate: preview.lastDate)
    }

    // MARK: Reading

    private static func parse(_ data: Data, groups: [AccountGroupSnapshot]) throws -> [Row] {
        let table: [[String]]
        do { table = try LedgerCSVFormat.rows(data) } catch {
            throw LedgerCSVImportFailure.format([LedgerCSVImportIssue(line: 1, reason: String(localized: "文件不是完整的 CSV（有没关上的引号）。"))])
        }
        // 阶段 4: a Chinese or an English header row; values may be either language.
        guard let header = table.first,
              header == LedgerCSVFormat.headers(.chinese) || header == LedgerCSVFormat.headers(.english) else {
            throw LedgerCSVImportFailure.format([LedgerCSVImportIssue(
                line: 1, reason: String(localized: "第一行的列名不是简记 3.0 的导出格式。"))])
        }
        guard table.count > 1 else {
            throw LedgerCSVImportFailure.format([LedgerCSVImportIssue(line: 1, reason: String(localized: "文件里没有记录。"))])
        }
        var issues: [LedgerCSVImportIssue] = []
        var rows: [Row] = []
        var unknown: [String] = []
        let names = Dictionary(grouping: groups, by: \.name)
        for (offset, cells) in table.dropFirst().enumerated() {
            let line = offset + 2
            if cells.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            do {
                let row = try parseRow(cells, line: line)
                for movement in row.movements {
                    switch names[movement.account]?.count ?? 0 {
                    case 0: if !unknown.contains(movement.account) { unknown.append(movement.account) }
                    case 1:
                        // 2026-11-23: a transport card or "other" account
                        // never gets a second currency.
                        if let group = names[movement.account]?.first, group.type.isSingleCurrency,
                           !group.lines.contains(where: { $0.currency == movement.currency }) {
                            throw issue(String(localized: "“\(movement.account)”是“\(group.type.localizedName)”类账户，只有 \(group.lines.first?.currency ?? "") 一个币种，不能导入 \(movement.currency) 的记录。"))
                        }
                    default: throw issue(String(localized: "账户名“\(movement.account)”有同名的两个账户，请先改名。"))
                    }
                }
                rows.append(row)
            } catch let error as RowError {
                issues.append(LedgerCSVImportIssue(line: line, reason: error.reason))
            }
        }
        if !issues.isEmpty { throw LedgerCSVImportFailure.format(issues) }
        if !unknown.isEmpty { throw LedgerCSVImportFailure.accounts(unknown) }
        return rows
    }

    private struct RowError: Error { let reason: String }
    private static func issue(_ reason: String) -> RowError { RowError(reason: reason) }

    private static func parseRow(_ cells: [String], line: Int) throws -> Row {
        guard cells.count == LedgerCSVColumn.allCases.count else {
            throw issue(String(localized: "这一行有 \(cells.count) 列，应该是 \(LedgerCSVColumn.allCases.count) 列。"))
        }
        func value(_ column: LedgerCSVColumn) -> String {
            let raw = cells[LedgerCSVColumn.allCases.firstIndex(of: column)!].trimmingCharacters(in: .whitespaces)
            // Export marks text that looks like a formula with "文本：" / "Text: ".
            for prefix in [LedgerCSVLanguage.chinese.textPrefix, LedgerCSVLanguage.english.textPrefix]
            where raw.hasPrefix(prefix) { return String(raw.dropFirst(prefix.count)) }
            return raw
        }
        func text(_ column: LedgerCSVColumn) -> String? {
            let result = value(column)
            return result.isEmpty ? nil : result
        }
        func currencyCode(_ column: LedgerCSVColumn, allowsOutside: Bool = false) throws -> String {
            let code = value(column).uppercased()
            guard !code.isEmpty else { throw issue(String(localized: "缺少“\(column.header(.current))”这一列的值。")) }
            guard CurrencyTable.currency(code) != nil || allowsOutside && OutsideCurrencyTable.contains(code) else {
                throw issue(String(localized: "币种 \(code) 不在支持的 \(CurrencyTable.all.count) 种里。"))
            }
            return code
        }
        func money(_ column: LedgerCSVColumn, currency: String) throws -> Int64 {
            let raw = value(column)
            guard !raw.isEmpty else { throw issue(String(localized: "“\(column.header(.current))”是空的。")) }
            guard let cents = try? Money.parseSigned(raw, currency: currency) else {
                throw issue(String(localized: "“\(column.header(.current))”不是数字：“\(raw)”。"))
            }
            return cents
        }

        let dayText = value(.date)
        guard let date = day(dayText) else { throw issue(String(localized: "日期格式不对，应写成 2026-11-20。")) }
        let kind = value(.kind)
        let purpose = value(.purpose)
        let match = LedgerCSVLanguage.matches
        let type: TransactionType
        if match(kind, "支出") { type = .personalExpense }
        else if match(kind, "收入") { type = .personalIncome }
        else if match(kind, "资金往来") {
            if ["兑换／转账", "兑换/转账", "账户间转账"].contains(where: { match(purpose, $0) }) { type = .internalTransfer }
            else if match(purpose, "代付或非个人收付") { type = .nonPersonalPayment }
            else if match(purpose, "余额调整") { type = .balanceAdjustment }
            else { throw issue(String(localized: "资金往来的用途只能写“兑换／转账”“代付或非个人收付”或“余额调整”。")) }
        } else { throw issue(String(localized: "类型只能写“支出”“收入”或“资金往来”。")) }
        guard let description = text(.description) else { throw issue(String(localized: "缺少“内容”。")) }
        let isPersonal = type == .personalExpense || type == .personalIncome
        let currency = try currencyCode(.currency, allowsOutside: isPersonal)
        let actual = try money(.actual, currency: currency)
        switch type {
        case .personalExpense: guard actual < 0 else { throw issue(String(localized: "支出的金额应该是负数。")) }
        case .personalIncome: guard actual > 0 else { throw issue(String(localized: "收入的金额应该是正数。")) }
        default: guard actual == 0 else { throw issue(String(localized: "资金往来的实际个人收支应该是 0。")) }
        }
        var category: TransactionCategory?
        if type == .personalExpense || type == .personalIncome {
            let allowed = type == .personalExpense ? TransactionCategory.expenseCategories : TransactionCategory.incomeCategories
            guard let found = allowed.first(where: { match(value(.category), $0.displayName) }) else {
                throw issue(type == .personalExpense ? String(localized: "分类“\(value(.category))”不是支出分类。")
                            : String(localized: "分类“\(value(.category))”不是收入分类。"))
            }
            category = found
        }
        let locationName = value(.location)
        let location: String
        if locationName.isEmpty { location = LocationTable.legacyCode } else {
            guard let found = LocationTable.all.first(where: { match(locationName, $0.name) }) else {
                throw issue(String(localized: "所在地“\(locationName)”不在支持的地点里。"))
            }
            location = found.code
        }

        var movements: [Movement] = []
        if type == .internalTransfer, text(.fromAccount) != nil || text(.toAccount) != nil {
            // 兑换／转账 ends; imported records never wait (不进待补充).
            for (account, amount, code, sign) in [(LedgerCSVColumn.fromAccount, LedgerCSVColumn.fromAmount,
                                                   LedgerCSVColumn.fromCurrency, Int64(-1)),
                                                  (.toAccount, .toAmount, .toCurrency, 1)] {
                guard let name = text(account) else { throw issue(String(localized: "兑换／转账要有“从账户”和“到账户”。")) }
                let endCurrency = try currencyCode(code)
                guard text(amount) != nil else { throw issue(String(localized: "兑换／转账两端金额都要填，导入的记录不能留待补充。请在文件里补上金额或删掉这一行，再重新导入。")) }
                let cents = try money(amount, currency: endCurrency)
                guard cents > 0 else { throw issue(String(localized: "“\(amount.header(.current))”应该是正数。")) }
                movements.append(Movement(account: name, currency: endCurrency, cents: sign * cents))
            }
        } else {
            for (account, code, change) in [(LedgerCSVColumn.account1, LedgerCSVColumn.account1Currency,
                                             LedgerCSVColumn.account1Change),
                                            (.account2, .account2Currency, .account2Change)] {
                guard let name = text(account) else { continue }
                let lineCurrency = try currencyCode(code)
                let cents = try money(change, currency: lineCurrency)
                guard cents != 0 else { throw issue(String(localized: "“\(change.header(.current))”不能是 0。")) }
                movements.append(Movement(account: name, currency: lineCurrency, cents: cents))
            }
        }
        // 3.15: a price in an outside currency counts by what was charged.
        if OutsideCurrencyTable.contains(currency) {
            guard movements.count == 1 else {
                throw issue(String(localized: "\(currency) 的记录要写明实际扣款的账户、币种和金额，导入的记录不能留待补充。请在文件里补上或删掉这一行，再重新导入。"))
            }
            guard (movements[0].cents < 0) == (actual < 0) else {
                throw issue(String(localized: "账户变化和类型对不上，请核对账户和金额。"))
            }
        }
        let rmb = match(value(.payment), "人民币支付") && movements.isEmpty && type == .personalExpense
        let values = TransactionFinancials(actualAmountCents: actual,
            movements: movements.map { AccountMovement(accountID: UUID(), deltaCents: $0.cents) },
            paymentMethod: rmb ? .rmb : (movements.isEmpty ? nil : .sgdAccount))
        do {
            try SpecialFinancialValidation.validate(values, type: type, allowUnassignedNonPersonal: true)
        } catch {
            throw issue(type == .internalTransfer ? String(localized: "兑换／转账要一端转出（负）、一端转入（正）。")
                        : String(localized: "账户变化和类型对不上，请核对账户和金额。"))
        }
        if movements.count == 2, movements[0].account == movements[1].account,
           movements[0].currency == movements[1].currency {
            throw issue(String(localized: "同一个账户的同一币种不能出现两次。"))
        }
        let settlementText = value(.settlement)
        let settlement: SettlementStatus? = switch true {
        case match(settlementText, "未结清"): .unsettled
        case match(settlementText, "部分结清"): .partiallySettled
        case match(settlementText, "已结清"): .settled
        default: nil
        }
        return Row(line: line, date: date, type: type, category: category, description: description,
                   actual: actual, currency: currency, location: location, rmb: rmb, movements: movements,
                   merchant: text(.merchant), notes: text(.notes), settlement: settlement)
    }

    private static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]) else { return nil }
        let calendar = LedgerTransaction.transactionCalendar
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day)
        else { return nil }
        return date
    }

    private static func summary(_ rows: [Row], duplicateCount: Int = 0) throws -> LedgerCSVImportPreview {
        var expenses: [String: Int64] = [:], incomes: [String: Int64] = [:]
        for row in rows where row.type == .personalExpense || row.type == .personalIncome {
            let income = row.type == .personalIncome
            let isOutside = OutsideCurrencyTable.contains(row.currency)
            let counted = isOutside ? row.movements[0].cents : row.actual
            let currency = isOutside ? row.movements[0].currency : row.currency
            let current = (income ? incomes : expenses)[currency, default: 0]
            let (next, overflow) = current.addingReportingOverflow(income || counted == .min ? counted : -counted)
            guard !overflow, counted != .min else {
                throw LedgerCSVImportFailure.format([LedgerCSVImportIssue(line: row.line, reason: String(localized: "金额合计超出可保存的范围。"))])
            }
            if income { incomes[currency] = next } else { expenses[currency] = next }
        }
        let order: ([String: Int64]) -> [(currency: String, cents: Int64)] = { totals in
            totals.keys.sorted { CurrencyTable.order($0) < CurrencyTable.order($1) }.map { ($0, totals[$0]!) }
        }
        let dates = rows.map(\.date)
        return LedgerCSVImportPreview(rowCount: rows.count, duplicateCount: duplicateCount,
                                      firstDate: dates.min() ?? .now, lastDate: dates.max() ?? .now,
                                      expenses: order(expenses), incomes: order(incomes))
    }
}
