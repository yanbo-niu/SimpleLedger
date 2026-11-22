import Foundation
import Testing
@testable import SimpleLedger

/// 3.0 内部调整（2026-11-22）: the AI 记账说明 text follows the tables and
/// the prompt rules it describes.
@MainActor
struct Release30GuideTests {
    private var text: String {
        AIBookkeepingGuide.sections.flatMap { [$0.title] + $0.points }.joined(separator: "\n")
    }

    @Test func coversTheRequestedTopics() {
        for words in ["不调用 AI", "AI 转录", "实际付出或收到", "已经扣除了优惠", "余额减少",
                      "默认币种", "记住我的支付习惯", "待补充", "不做汇率换算", "请你确认"] {
            #expect(text.contains(words), "missing: \(words)")
        }
    }

    @Test func currenciesPlacesAndCategoriesComeFromTheTables() {
        for location in LocationTable.all {
            #expect(text.contains("\(location.name) → \(location.defaultCurrency)"))
        }
        for currency in CurrencyTable.all { #expect(text.contains(currency.name)) }
        for category in TransactionCategory.incomeCategories { #expect(text.contains(category.displayName)) }
    }

    /// The guide repeats prompt rules; both must still say them.
    @Test func matchesThePromptRules() {
        let prompt = ParsingContract.instructions
        #expect(prompt.contains("用户写出的金额永远是实际付出或实际收到的钱"))
        #expect(prompt.contains("这里的“减”是账户余额减少"))
        #expect(prompt.contains("禁止查询或编造汇率，禁止换算"))
        #expect(prompt.contains("paymentPreferences"))
        #expect(CandidateCurrencyDecision.fallbackCurrency(account: nil, location: LocationTable.all[1].code)
                == LocationTable.all[1].defaultCurrency)
    }
}
