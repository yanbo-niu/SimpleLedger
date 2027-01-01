import Foundation
import Testing
@testable import SimpleLedger

/// 3.7：「其他 AI」提示词的结构：说明只用英文、分段固定、内容由各张表生成。
/// 记账是否准确由 `Release37OtherAIEvalTests` 用真实 AI 的回复评分，这里不判断。
@MainActor
struct Release37OtherAIPromptTests {
    private func prompt(_ notes: [String] = ["ZZNOTE"]) -> String {
        let items = notes.map { OtherAIPrompt.Note(id: UUID(), text: $0, createdAt: .now, location: "SG") }
        return OtherAIPrompt.text(notes: items, allNoteIDs: items.map(\.id), accounts: [])
    }

    @Test func instructionsContainNoChineseOutsideTheAllowedData() {
        // Everything before the notes, without quoted examples and table words.
        var text = prompt().components(separatedBy: "\nNOTES\n")[0]
            .replacingOccurrences(of: OtherAIPrompt.marker, with: "")
        text = text.replacingOccurrences(of: "\"[^\"\n]*\"", with: "", options: .regularExpression)
        let names = TransactionCategory.allCases.map(\.displayName) + CurrencyTable.all.flatMap(\.aiNames)
        for name in names.sorted(by: { $0.count > $1.count }) { text = text.replacingOccurrences(of: name, with: "") }
        let left = text.filter { String($0).range(of: "[\\p{Han}，。；：（）、]", options: .regularExpression) != nil }
        #expect(left.isEmpty, "\(left)")
    }

    @Test func sectionsComeOnceAndInOrder() {
        let lines = prompt().components(separatedBy: "\n")
        let headings = ["AMOUNT (most important)", "WHEN TO ASK", "TYPE", "REPLIES", "CURRENCY", "CSV", "FINAL MESSAGE",
                        "MY ACCOUNTS (name | type | currencies)", "NOTES"]
        #expect(lines.filter(headings.contains) == headings)
        #expect(lines[0] == OtherAIPrompt.marker)
        let rules = lines.filter { $0.hasPrefix("- ") }
        #expect(Set(rules).count == rules.count)
    }

    @Test func tablesFillThePrompt() {
        let text = prompt()
        #expect(text.contains("First line, exactly: " + OtherAICSVColumn.header))
        for currency in CurrencyTable.all { #expect(text.contains("\(currency.code) (\(currency.aiNames[0])")) }
        for category in TransactionCategory.expenseCategories + TransactionCategory.incomeCategories {
            #expect(text.contains("\(category.displayName) = "))
        }
        for type in OtherAIRowType.allCases { #expect(text.contains("- \(type.rawValue): ")) }
        #expect(text.contains("do not ask about accounts"))
    }
}
