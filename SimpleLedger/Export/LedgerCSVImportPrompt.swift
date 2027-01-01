import Foundation

/// 3.0 stage 6: the prompt shown on the import page for turning another file
/// (an old 2.x CSV, someone else's records) into the 3.0 format with an
/// outside AI. Built only from the shared column definition, the currency and
/// location tables, the categories and the current account names.
enum LedgerCSVImportPrompt {
    /// 阶段 4: follows the app language; the English prompt asks for the
    /// English headers and words, which the import page also accepts.
    static func text(accountNames: [String], language: LedgerCSVLanguage = .current) -> String {
        language == .chinese ? chinese(accountNames: accountNames) : english(accountNames: accountNames)
    }

    private static func english(accountNames: [String]) -> String {
        let columns = LedgerCSVColumn.allCases.enumerated()
            .map { "\($0.offset + 1). \($0.element.englishName): \($0.element.meaning)" }
            .joined(separator: "\n")
        let word = LedgerCSVLanguage.english.word
        let expense = TransactionCategory.expenseCategories.map { word($0.displayName) }.joined(separator: ", ")
        let income = TransactionCategory.incomeCategories.map { word($0.displayName) }.joined(separator: ", ")
        let accounts = accountNames.isEmpty ? "(no accounts yet; leave every account column blank)"
            : accountNames.map { "“\($0)”" }.joined(separator: ", ")
        return """
        Convert the records file I send you into a CSV that SimpleLedger \(LedgerCSVFormat.version) can import. Rules:
        1. Start your reply with the complete CSV, and only the CSV: no explanation, no code block.
        2. The first row is the header and must match exactly: \(LedgerCSVFormat.headers(.english).joined(separator: ","))
        3. Then one row per record, \(LedgerCSVColumn.allCases.count) columns each; leave missing values blank. What each column means:
        \(columns)
        4. Currency may only be: \(CurrencyTable.all.map(\.code).joined(separator: ", ")). Only the Currency column of an expense or income may also have another ISO 4217 code such as USD; account 1 with its currency and change is then required. Region may only be: \(LocationTable.all.map { word($0.name) }.joined(separator: ", ")).
        5. Expense categories may only be: \(expense). Income categories may only be: \(income).
        6. Use only these account names (exactly as in my app): \(accounts). Don't make up accounts that don't match; leave those columns blank.
        7. Amounts are plain numbers with at most two decimal places and no thousands separators. Put a cell in double quotes when its text has a comma, quote or line break.
        8. Don't guess: leave out any row where the date, amount, currency or direction is unclear. After the CSV, add a section titled “Unclear rows” listing each one's original text and what is unclear.
        """
    }

    private static func chinese(accountNames: [String]) -> String {
        let columns = LedgerCSVColumn.allCases.enumerated()
            .map { "\($0.offset + 1). \($0.element.rawValue)：\($0.element.meaning)" }
            .joined(separator: "\n")
        let expense = TransactionCategory.expenseCategories.map(\.displayName).joined(separator: "、")
        let income = TransactionCategory.incomeCategories.map(\.displayName).joined(separator: "、")
        let accounts = accountNames.isEmpty ? "（还没有账户，账户相关的列一律留空）"
            : accountNames.map { "“\($0)”" }.joined(separator: "、")
        return """
        请把我发给你的账目文件，转成简记 \(LedgerCSVFormat.version) 能导入的 CSV。要求：
        1. 回复里先给完整的 CSV，只放 CSV 内容，不要解释，不要代码块。
        2. 第一行是列名，必须一字不差：\(LedgerCSVFormat.headers(.chinese).joined(separator: ","))
        3. 之后每笔一行，共 \(LedgerCSVColumn.allCases.count) 列，没有的值留空。每列的意思：
        \(columns)
        4. 币种只能写：\(CurrencyTable.all.map(\.code).joined(separator: "、"))。只有支出或收入的“币种”列还可以写其他 ISO 4217 代码（如 USD），这时必须写账户 1、它的币种和变化。所在地只能写：\(LocationTable.all.map(\.name).joined(separator: "、"))。
        5. 支出分类只能写：\(expense)。收入分类只能写：\(income)。
        6. 账户名只能用这些（和我 App 里完全一样）：\(accounts)。对不上的账户不要编，那几列留空。
        7. 金额只写数字，最多两位小数，不加千位逗号；文本里有逗号、引号或换行时整格加双引号。
        8. 不要猜：日期、金额、币种、收支方向任何一项拿不准的行，不要放进 CSV；在 CSV 之后另起一段，标题写“不确定的行”，逐条写出原文和拿不准的地方。
        """
    }
}
