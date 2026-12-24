import Foundation
import Testing
@testable import SimpleLedger

/// 3.4（2026-12-21 用户要求）：App 内提示词 1.4 新增 R7。「其他 AI」提示词 3.7 重写，检查在
/// `Release37OtherAIPromptTests` 和 `Release37OtherAIEvalTests`。
@MainActor
struct Release34Tests {
    @Test func inAppPromptHasTheStatedAmountRule() {
        #expect(ParsingContract.promptVersion == "1.5")
        #expect(ParsingContract.baseInstructions.contains("\nR7 用户说的金额就是要记的金额"))
        #expect(ParsingContract.baseInstructions.contains("“两个人吃麻辣香锅花了9.3”→一笔 personalExpense、actualAmount=-9.30"))
    }
}
