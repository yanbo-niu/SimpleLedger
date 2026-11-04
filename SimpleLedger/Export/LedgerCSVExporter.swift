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
            "所选账目的文本含表格不支持的控制字符，未生成文件。请检查内容、账户名称、商家和备注后重试。"
        case .invalidRecordDate:
            "所选账目的日期信息无效，未生成文件。请先核对账目。"
        }
    }
}

/// CSV generation is deterministic and read-only. Approval comes from the same
/// formal-ledger boundary as accounting, never a RawEntry or candidate status.
enum LedgerCSVExporter {
    static let headers = [
        "交易ID", "日期", "内容", "类型/用途", "类别", "实际个人收支 SGD", "支付方式",
        "账户1 ID", "账户1名称", "账户1变化 SGD", "账户2 ID", "账户2名称", "账户2变化 SGD",
        "商家/地点", "备注", "复核状态", "结清状态", "来源原文ID", "创建时间", "修改时间"
    ]

    static func generate(in container: ModelContainer, startDate: Date,
                         endDate: Date) throws -> LedgerCSVSnapshot {
        let interval = try FinancialSummaryCalendar.customInterval(startDate: startDate, endDate: endDate)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accountQuery = FetchDescriptor<SGDAccount>()
        accountQuery.includePendingChanges = false
        let accounts = try context.fetch(accountQuery)
        let accountIDs = Set(accounts.map(\.id))
        guard accountIDs.count == accounts.count else { throw FinancialError.duplicateIdentity }
        let names = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        let selected = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { FinancialSummaryCalendar.contains($0.transactionDate, in: interval) }
            .sorted {
                if $0.transactionDate != $1.transactionDate { return $0.transactionDate < $1.transactionDate }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        guard Set(selected.map(\.id)).count == selected.count else { throw FinancialError.duplicateIdentity }

        let dayFormatter = formatter("yyyy-MM-dd")
        let timestampFormatter = formatter("yyyy-MM-dd'T'HH:mm:ss.SSSXXX")
        var csv = "\u{FEFF}" + headers.map { quoted($0) }.joined(separator: ",") + "\r\n"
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
            var cells = [
                quoted(transaction.id.uuidString),
                quoted(dayFormatter.string(from: transaction.transactionDate)),
                try userText(transaction.transactionDescription, protectedCount: &protectedCount),
                quoted(LedgerPresentation.typeName(transaction.type)),
                quoted(transaction.category?.displayName ?? ""),
                SGDAmount.formatted(financials.actualAmountCents),
                quoted(paymentName(financials))
            ]
            for index in 0..<2 {
                if financials.movements.indices.contains(index) {
                    let movement = financials.movements[index]
                    cells += [
                        quoted(movement.accountID.uuidString),
                        try userText(names[movement.accountID]!, protectedCount: &protectedCount),
                        SGDAmount.formatted(movement.deltaCents)
                    ]
                } else {
                    cells += ["", "", ""]
                }
            }
            cells += [
                try userText(transaction.merchantOrLocation ?? "", protectedCount: &protectedCount),
                try userText(transaction.notes ?? "", protectedCount: &protectedCount),
                quoted(transaction.reviewStatus == .approved ? "已批准" : "无需复核"),
                quoted(settlementName(transaction.settlementStatus)),
                quoted(transaction.sourceRawEntryID?.uuidString ?? ""),
                quoted(timestampFormatter.string(from: transaction.createdAt)),
                quoted(timestampFormatter.string(from: transaction.modifiedAt))
            ]
            csv += cells.joined(separator: ",") + "\r\n"
            exportedIDs.append(transaction.id)
            deletionVersions[transaction.id] = try ExportedTransactionVersion(transaction)
        }
        let lastDay = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1, to: interval.end)!
        let filename = "简记_\(dayFormatter.string(from: interval.start))_至_\(dayFormatter.string(from: lastDay)).csv"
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

    private static func paymentName(_ values: TransactionFinancials) -> String {
        switch values.paymentMethod {
        case .rmb: "人民币支付"
        case .sgdAccount: "SGD 账户"
        case nil: values.movements.isEmpty ? "未指定账户" : "支付方式未指定"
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
    static func userText(_ value: String, protectedCount: inout Int) throws -> String {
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
            return quoted("文本：" + value)
        }
        return quoted(value)
    }
}
