import Foundation

/// 3.1「其他 AI」提示词：轻点「其他 AI」时直接复制到剪贴板，界面上不显示。
/// 用英文写（各家 AI 最稳），由当前数据生成：账户（不带余额）、分类、币种表、
/// 所在地、今天日期、选中的原文。CSV 列见 `OtherAICSVColumn`；与 App 内提示词
/// 共用的记账习惯见 `BookkeepingConventions`。
/// ★ 改这里的规则时，同步检查 `OtherAICSVReader`、`OtherAIImport` 的读法。★
enum OtherAIPrompt {
    struct Note {
        let id: UUID
        let text: String
        let createdAt: Date
        /// Location code the note was saved in (nil: before 3.0, Singapore).
        let location: String?
    }

    /// The first line; the reader refuses a clipboard that still holds the prompt.
    static let marker = "SimpleLedger · notes to CSV"

    /// User decision 2026-12-12 (DESIGN_3.1 revision §2), verbatim.
    static let askFirstRule = "If anything is unclear or you cannot decide (amount, currency, account, category, date, or which note a row belongs to), do NOT guess. Ask me short questions first and wait for my answers. Only after that, output the final CSV. The final message must contain only the CSV."

    static func text(notes: [Note], allNoteIDs: [UUID], accounts: [AccountGroupSnapshot],
                     location: String, now: Date = .now) -> String {
        let types = OtherAIRowType.allCases.map(\.rawValue).joined(separator: " | ")
        let currencies = CurrencyTable.all
            .map { "\($0.code) (\(distinct([$0.name, AppText.english($0.name), $0.symbol]).joined(separator: ", ")))" }
            .joined(separator: "; ")
        let expense = TransactionCategory.expenseCategories.map { categoryName($0) }.joined(separator: ", ")
        let income = TransactionCategory.incomeCategories.map { categoryName($0) }.joined(separator: ", ")
        let accountLines = accounts.isEmpty ? "(none yet: leave account and to_account empty)"
            : accounts.map { accountLine($0) }.joined(separator: "\n")
        let noteBlocks = notes.map { note in
            let place = locationName(note.location ?? LocationTable.legacyCode)
            return "[\(OtherAINoteID.make(for: note.id, among: allNoteIDs))] saved \(timestamp(note.createdAt)) in \(place)\n\(note.text)"
        }.joined(separator: "\n\n")
        let here = LocationTable.location(location)

        return """
        \(marker)
        You help me log the notes below in my iPhone bookkeeping app. Turn them into CSV rows.

        HOW TO ANSWER
        \(askFirstRule)
        Write the CSV as plain text: no code block, no explanation before or after it.

        CSV FORMAT
        1. The first line is exactly: \(OtherAICSVColumn.header)
        2. One row per transaction. A note can give zero, one or several rows. Every row starts with the id of its note, e.g. \(notes.first.map { OtherAINoteID.make(for: $0.id, among: allNoteIDs) } ?? "N1A2B3C").
        3. Put a cell in double quotes when it contains a comma, a quote or a line break; write a quote inside it as "".
        4. type is one of: \(types)
           - expense: my own spending. income: money that is really mine (pay, scholarship, money from family, red packets; refunds, deposit returns and cashback only when the note says so).
           - transfer: money between my own accounts, or changed into another currency (cash withdrawal, card top-up, currency exchange). account = where it leaves, to_account = where it arrives, amount = amount sent, to_amount = amount received (empty if the same), to_currency = currency received (empty if the same).
           - fund_out: money that leaves my account but is not my spending (paying for someone else, lending). fund_in: money that comes in but is not my income (a friend paying me back). Use only account for these.
        5. amount and to_amount: positive numbers, at most 2 decimals, no currency symbol, no thousands separator. Copy the number in the note; never convert currencies or use exchange rates.
        6. currency: \(currencies). Leave it empty when the note names no currency; the app then uses the currency of the place the note was saved. If the note uses a currency not in this list, write its 3-letter code.
        7. category: for expense one of: \(expense). For income one of: \(income). Empty for the other types. Use these names exactly.
        8. account: exactly one of my account names below, or empty when the note does not say which. Never invent an account.
        9. date: YYYY-MM-DD HH:MM. "Today", "yesterday" etc. count from when the note was saved, not from today. Leave it empty to use the note's saved time.
        10. content: a short title of a few words, in the note's language. merchant: shop or place (optional). note: extra details (optional).

        MY BOOKKEEPING CONVENTIONS (written in Chinese; follow them exactly)
        - \(BookkeepingConventions.paidAmount)
        - \(BookkeepingConventions.noInferredDiscount)
        - "X减Y", "X扣了Y", "X付了Y", "X刷了Y" (X = cash, a card or an account) mean I paid Y from X: an expense. "减" here is my balance going down, not a discount or a balance adjustment. "X加Y", "X收到Y" mean X received Y.
        - No account named is fine: leave account empty instead of asking.

        MY ACCOUNTS (name | type | currencies | main currency)
        \(accountLines)

        WHERE I AM NOW: \(here.map { "\(locationName($0.code)), default currency \($0.defaultCurrency)" } ?? location)
        TODAY: \(timestamp(now))

        NOTES
        \(noteBlocks)
        """
    }

    private static func distinct(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    private static func categoryName(_ category: TransactionCategory) -> String {
        let english = AppText.english(category.displayName)
        return english == category.displayName ? category.displayName : "\(category.displayName) (\(english))"
    }

    private static func accountLine(_ account: AccountGroupSnapshot) -> String {
        let currencies = account.lines.map(\.currency).joined(separator: ", ")
        return "- \(account.name) | \(AppText.english(account.type.displayName)) | \(currencies) | \(account.primaryCurrency ?? "-")"
    }

    private static func locationName(_ code: String) -> String {
        guard let location = LocationTable.location(code) else { return code }
        let english = AppText.english(location.name)
        return english == location.name ? location.name : "\(english) (\(location.name))"
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
