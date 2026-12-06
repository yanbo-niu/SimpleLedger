import Foundation
import SwiftData

/// An immutable, local snapshot of one export. No managed models or credentials
/// cross this boundary; later edits cannot change the file already being saved.
struct LedgerCSVSnapshot {
    let data: Data
    let transactionIDs: [UUID]
    let deletionVersions: [UUID: ExportedTransactionVersion]
    let excludedTransactionIDs: Set<UUID>
    let protectedTextCellCount: Int
    let filename: String
    let interval: DateInterval
}

enum LedgerCSVExportError: LocalizedError, Equatable {
    case unsupportedControlCharacter
    case invalidRecordDate

    var errorDescription: String? {
        switch self {
        case .unsupportedControlCharacter:
            String(localized: "所选交易的文本含表格不支持的控制字符，未生成文件。请检查内容、账户名称、商家和备注后重试。")
        case .invalidRecordDate:
            String(localized: "所选交易的日期信息无效，未生成文件。请先核对交易。")
        }
    }
}

/// CSV generation is deterministic and read-only. Approval comes from the same
/// formal-ledger boundary as accounting, never a RawEntry or candidate status.
enum LedgerCSVExporter {
    /// v2.5: human-readable columns only; no database IDs, UUIDs or enum codes.
    /// 3.0: the columns come from `LedgerCSVFormat` (shared with import).
    /// Export-then-delete uses the in-memory ID snapshot, never these columns.
    static var headers: [String] { LedgerCSVFormat.headers }

    /// 阶段 4: `language` (default: the app's) sets the headers, fixed words,
    /// text prefix and file name; dates and amounts are written the same way.
    static func generate(in container: ModelContainer, startDate: Date, endDate: Date,
                         language: LedgerCSVLanguage = .current) throws -> LedgerCSVSnapshot {
        let interval = try FinancialSummaryCalendar.customInterval(startDate: startDate, endDate: endDate)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accountQuery = FetchDescriptor<SGDAccount>()
        accountQuery.includePendingChanges = false
        let accounts = try context.fetch(accountQuery)
        let accountIDs = Set(accounts.map(\.id))
        guard accountIDs.count == accounts.count else { throw FinancialError.duplicateIdentity }
        let names = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        let currencies = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.currencyCode) })
        let selected = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { FinancialSummaryCalendar.contains($0.transactionDate, in: interval) }
            .sorted {
                if $0.transactionDate != $1.transactionDate { return $0.transactionDate < $1.transactionDate }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        guard Set(selected.map(\.id)).count == selected.count else { throw FinancialError.duplicateIdentity }

        let dayFormatter = formatter("yyyy-MM-dd")
        let timestampFormatter = formatter("yyyy-MM-dd HH:mm")
        var csv = "\u{FEFF}" + LedgerCSVFormat.headers(language).map { quoted($0) }.joined(separator: ",") + "\r\n"
        let word = language.word
        let prefix = language.textPrefix
        var exportedIDs: [UUID] = []
        var deletionVersions: [UUID: ExportedTransactionVersion] = [:]
        var excludedIDs: Set<UUID> = []
        var protectedCount = 0

        for transaction in selected {
            guard FinancialLedgerReader.isApproved(transaction) else {
                excludedIDs.insert(transaction.id)
                continue
            }
            let financials = try transaction.readFinancials()
            try FinancialEngine.validate(financials, accountIDs: accountIDs)
            guard [transaction.transactionDate, transaction.createdAt, transaction.modifiedAt]
                .allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }) else {
                throw LedgerCSVExportError.invalidRecordDate
            }
            // Explicit allowlist: no originalInput, full source text, candidate
            // payload, account balance, settings, keychain access or logs.
            let code = transaction.currencyCode
            var cell: [LedgerCSVColumn: String] = [
                .date: quoted(dayFormatter.string(from: transaction.transactionDate)),
                .kind: quoted(word(kindName(transaction.type))),
                .purpose: quoted(word(purposeName(transaction.type))),
                .category: quoted(transaction.category.map { word($0.displayName) } ?? ""),
                .description: try userText(transaction.transactionDescription, protectedCount: &protectedCount, prefix: prefix),
                .actual: Money.formatted(financials.actualAmountCents, currency: code),
                .currency: quoted(code),
                .location: quoted(word(LocationTable.name(transaction.locationCode))),
                .payment: try userText(paymentName(financials, names: names, language: language),
                                       protectedCount: &protectedCount, prefix: prefix),
                .merchant: try userText(transaction.merchantOrLocation ?? "", protectedCount: &protectedCount, prefix: prefix),
                .notes: try userText(transaction.notes ?? "", protectedCount: &protectedCount, prefix: prefix),
                .settlement: quoted(word(settlementName(transaction.settlementStatus))),
                .createdAt: quoted(timestampFormatter.string(from: transaction.createdAt)),
                .modifiedAt: quoted(timestampFormatter.string(from: transaction.modifiedAt)),
                .awaiting: quoted(transaction.isAwaitingAmount ? word("待补充")
                                  : (transaction.crossCurrencySlot != nil ? word("已补充") : ""))
            ]
            let movementColumns: [(LedgerCSVColumn, LedgerCSVColumn, LedgerCSVColumn)] = [
                (.account1, .account1Currency, .account1Change), (.account2, .account2Currency, .account2Change)
            ]
            for (index, columns) in movementColumns.enumerated() where financials.movements.indices.contains(index) {
                let movement = financials.movements[index]
                let lineCurrency = currencies[movement.accountID] ?? code
                cell[columns.0] = try userText(names[movement.accountID]!, protectedCount: &protectedCount, prefix: prefix)
                cell[columns.1] = quoted(lineCurrency)
                cell[columns.2] = Money.formatted(movement.deltaCents, currency: lineCurrency)
            }
            let delta: (UUID) -> Int64? = { id in financials.movements.first { $0.accountID == id }?.deltaCents }
            if transaction.type == .internalTransfer {
                // 3.0 兑换／转账: both ends with their own currency; an awaited
                // end has no amount yet.
                let ends: [(UUID?, LedgerCSVColumn, LedgerCSVColumn, LedgerCSVColumn)] = [
                    (transaction.sourceAccountID, .fromAccount, .fromAmount, .fromCurrency),
                    (transaction.destinationAccountID, .toAccount, .toAmount, .toCurrency)
                ]
                for (id, account, amount, currency) in ends {
                    guard let id, let name = names[id] else { continue }
                    let lineCurrency = currencies[id] ?? code
                    cell[account] = try userText(name, protectedCount: &protectedCount, prefix: prefix)
                    cell[amount] = delta(id).map { Money.unsignedFormatted($0, currency: lineCurrency) } ?? ""
                    cell[currency] = quoted(lineCurrency)
                }
            } else if let card = financials.crossCurrencyAccountID {
                let cardCurrency = currencies[card] ?? code
                cell[.charge] = delta(card).map { Money.unsignedFormatted($0, currency: cardCurrency) } ?? ""
                cell[.chargeCurrency] = quoted(cardCurrency)
            }
            let cells = LedgerCSVColumn.allCases.map { cell[$0] ?? "" }
            csv += cells.joined(separator: ",") + "\r\n"
            exportedIDs.append(transaction.id)
            deletionVersions[transaction.id] = try ExportedTransactionVersion(transaction)
        }
        let lastDay = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1, to: interval.end)!
        let first = dayFormatter.string(from: interval.start), last = dayFormatter.string(from: lastDay)
        let filename = language == .chinese ? "简记_\(first)_至_\(last).csv" : "SimpleLedger_\(first)_to_\(last).csv"
        return LedgerCSVSnapshot(data: Data(csv.utf8), transactionIDs: exportedIDs,
            deletionVersions: deletionVersions,
            excludedTransactionIDs: excludedIDs, protectedTextCellCount: protectedCount,
            filename: filename, interval: interval)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    private static func kindName(_ type: TransactionType) -> String {
        switch type {
        case .personalExpense: "支出"
        case .personalIncome: "收入"
        case .nonPersonalPayment, .internalTransfer, .balanceAdjustment: "资金往来"
        }
    }

    private static func purposeName(_ type: TransactionType) -> String {
        switch type {
        case .personalExpense, .personalIncome: ""
        case .nonPersonalPayment: "代付或非个人收付"
        case .internalTransfer: "兑换／转账"
        case .balanceAdjustment: "余额调整"
        }
    }

    /// An account name stays as the user wrote it; fixed words follow `language`.
    private static func paymentName(_ values: TransactionFinancials, names: [UUID: String],
                                    language: LedgerCSVLanguage) -> String {
        switch values.paymentMethod {
        case .rmb: language.word("人民币支付")
        case .sgdAccount:
            switch values.movements.count {
            case 1: names[values.movements[0].accountID] ?? language.word("账户")
            case 2: language.word("兑换／转账")
            default: language.word("账户")
            }
        case nil: language.word(values.movements.isEmpty ? "未指定账户" : "支付方式未指定")
        }
    }

    private static func settlementName(_ value: SettlementStatus?) -> String {
        switch value {
        case .unsettled: "未结清"
        case .partiallySettled: "部分结清"
        case .settled: "已结清"
        case nil: ""
        }
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // Kept as a pure internal boundary so control characters that a persistence
    // provider may normalize can also be verified before that normalization.
    static func userText(_ value: String, protectedCount: inout Int, prefix: String = "文本：") throws -> String {
        let scalars = value.unicodeScalars
        // Preserve tabs and all newline styles verbatim inside a quoted field.
        // Other control characters are not portable spreadsheet text: fail the
        // whole export instead of silently truncating or dropping characters.
        guard !scalars.contains(where: {
            $0.properties.generalCategory == .control && ![9, 10, 13].contains($0.value)
        }) else { throw LedgerCSVExportError.unsupportedControlCharacter }

        let firstContent = scalars.first {
            !CharacterSet.whitespacesAndNewlines.contains($0)
                && $0.properties.generalCategory != .control
                && $0.properties.generalCategory != .format
        }
        let hasLeadingControl = scalars.prefix {
            CharacterSet.whitespacesAndNewlines.contains($0)
                || $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
        }.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }
        let looksLikeFormulaOrNumber = firstContent.map {
            "=+-@＝＋－＠.'".unicodeScalars.contains($0) || (48...57).contains($0.value)
        } ?? false
        if hasLeadingControl || looksLikeFormulaOrNumber {
            protectedCount += 1
            // A visible literal prefix survives CSV re-saving; unlike quoting
            // alone or a spreadsheet's removable apostrophe, it is not syntax.
            // The complete original text remains after this documented marker.
            return quoted(prefix + value)
        }
        return quoted(value)
    }
}
