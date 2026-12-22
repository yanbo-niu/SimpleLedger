import Foundation
import Testing
@testable import SimpleLedger

/// 3.4（2026-12-21 用户要求）：「其他 AI」提示词——说的金额就是要记的金额、只在缺金额／账户时提问、
/// 不认识就上网查、写明的币种优先；App 内提示词 1.4 新增 R7。
@MainActor
struct Release34Tests {
    private func prompt() -> String {
        let id = UUID()
        let note = OtherAIPrompt.Note(id: id, text: "两个人吃麻辣香锅花了9.3", createdAt: .now, location: "SG")
        return OtherAIPrompt.text(notes: [note], allNoteIDs: [id], accounts: [], location: "SG")
    }

    @Test func copyPromptKeepsTheStatedAmount() {
        let text = prompt()
        #expect(text.contains(OtherAIPrompt.statedAmountRule))
        #expect(text.contains("Never divide it, multiply it, split it"))
        #expect(text.contains("\"两个人吃麻辣香锅花了9.3\" -> one expense of 9.3"))
        #expect(text.contains("\"现金减5.8\""))
        #expect(text.contains("\"请客\", \"AA\""))
    }

    @Test func copyPromptAsksOnlyAboutMissingAmountOrAccount() {
        let text = prompt()
        #expect(text.contains(OtherAIPrompt.askFirstRule))
        #expect(OtherAIPrompt.askFirstRule.hasPrefix("Ask me only when a note's amount is missing, its account is missing"))
        #expect(!text.contains("do NOT guess"))
        #expect(!text.contains("No account named is fine"))
    }

    @Test func copyPromptSearchesTheWebWhenUnsure() {
        let text = prompt()
        #expect(text.contains(OtherAIPrompt.webSearchRule))
        #expect(text.contains("search the web"))
        #expect(text.contains("Only search when unsure"))
        #expect(text.contains("make your best guess and say so in the note column"))
    }

    @Test func copyPromptPutsTheStatedCurrencyFirst() {
        let text = prompt()
        #expect(text.contains("The currency I state in a note always wins."))
        #expect(text.contains("(a fallback only, see rule 6)"))
    }

    @Test func inAppPromptHasTheStatedAmountRule() {
        #expect(ParsingContract.promptVersion == "1.5")
        #expect(ParsingContract.baseInstructions.contains("\nR7 用户说的金额就是要记的金额"))
        #expect(ParsingContract.baseInstructions.contains("“两个人吃麻辣香锅花了9.3”→一笔 personalExpense、actualAmount=-9.30"))
    }
}
