import Foundation

/// 3.0 stage 6: the prompt shown on the import page for turning another file
/// (an old 2.x CSV, someone else's records) into the 3.0 format with an
/// outside AI. Built only from the shared column definition, the currency and
/// location tables, the categories and the current account names.
enum LedgerCSVImportPrompt {
    static func text(accountNames: [String]) -> String {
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
        2. 第一行是列名，必须一字不差：\(LedgerCSVFormat.headers.joined(separator: ","))
        3. 之后每笔一行，共 \(LedgerCSVColumn.allCases.count) 列，没有的值留空。每列的意思：
        \(columns)
        4. 币种只能写：\(CurrencyTable.all.map(\.code).joined(separator: "、"))。所在地只能写：\(LocationTable.all.map(\.name).joined(separator: "、"))。
        5. 支出分类只能写：\(expense)。收入分类只能写：\(income)。
        6. 账户名只能用这些（和我 App 里完全一样）：\(accounts)。对不上的账户不要编，那几列留空。
        7. 金额只写数字，最多两位小数，不加千位逗号；文本里有逗号、引号或换行时整格加双引号。
        8. 不要猜：日期、金额、币种、收支方向任何一项拿不准的行，不要放进 CSV；在 CSV 之后另起一段，标题写“不确定的行”，逐条写出原文和拿不准的地方。
        """
    }
}
