import Foundation
import Testing
@testable import SimpleLedger

/// Deterministic title cleanup for new AI candidates. Live-model wording is
/// verified separately on device; these cover only the local post-processing.
@MainActor
struct CandidateTitleNormalizerTests {
    private func normalize(_ title: String, merchant: String? = nil,
                           category: TransactionCategory? = .meal) -> CandidateTitleNormalizer.Result {
        CandidateTitleNormalizer.normalize(title: title, merchant: merchant, category: category)
    }

    @Test(arguments: [
        ("从 Boon Lay 到学校的交通支出", "Boon Lay → 学校"),
        ("从Lakeside到Boonlay的交通费", "Lakeside → Boon Lay"),
        ("学校到boonlay交通费", "学校 → Boon Lay"),
        ("打车到学校", "打车到学校"),
        ("学校至 Boon Lay 往返交通", "学校 ⇄ Boon Lay"),
        ("学校往返boonlay", "学校 ⇄ Boon Lay"),
        ("Boon Lay → 学校", "Boon Lay → 学校")
    ])
    func transportRoutes(input: String, expected: String) {
        let result = normalize(input, category: .transport)
        #expect(result.title == expected)
        #expect(result.merchant == nil)
    }

    @Test(arguments: [
        ("买薯片", TransactionCategory.drinksAndSnacks, "薯片"),
        ("买海苔", .drinksAndSnacks, "海苔"),
        ("补课收入", .partTimeIncome, "补课"),
        ("买单", .meal, "买单"),
        ("交通费", .transport, "交通费"),
        ("学费", .education, "学费")
    ])
    func fillerAndCategoryWords(input: String, category: TransactionCategory, expected: String) {
        #expect(normalize(input, category: category).title == expected)
    }

    @Test func brandMovesToMerchant() {
        let given = normalize("麦当劳鳕鱼堡套餐", merchant: "麦当劳")
        #expect(given == .init(title: "鳕鱼堡套餐", merchant: "麦当劳"))
        let inferred = normalize("麦当劳鳕鱼堡套餐")
        #expect(inferred == .init(title: "鳕鱼堡套餐", merchant: "麦当劳"))
        #expect(normalize("鳕鱼堡套餐", merchant: "麦当劳") == inferred)
    }

    @Test func merchantSpellingIsCanonicalAndNeverInvented() {
        #expect(normalize("饭团", merchant: "7-11").merchant == "7-Eleven")
        #expect(normalize("鸡蛋", merchant: "fairprice", category: .groceries).merchant == "FairPrice")
        #expect(normalize("午饭").merchant == nil)
        #expect(normalize("   ").title == "")
    }

    @Test func normalizationIsIdempotent() {
        for (title, category) in [("从Lakeside到Boonlay的交通费", TransactionCategory.transport),
                                  ("买薯片", .drinksAndSnacks), ("麦当劳鳕鱼堡套餐", .meal)] {
            let once = normalize(title, category: category)
            #expect(normalize(once.title, merchant: once.merchant, category: category) == once)
        }
    }

    @Test func validatorAppliesTitleRulesToNewCandidates() throws {
        let text = "麦当劳鳕鱼堡套餐6.5"
        let row: [String: Any] = [
            "transactionDate": "2026-11-01", "type": "personalExpense", "category": "meal",
            "description": "麦当劳鳕鱼堡套餐", "actualAmount": "-6.50", "amountBasis": "sgd",
            "paymentMethod": NSNull(), "movements": [[String: Any]](),
            "merchantOrLocation": NSNull(), "notes": NSNull(),
            "sourceExcerpt": text, "ambiguities": [String]()]
        let data = try JSONSerialization.data(withJSONObject: ["candidates": [row], "ambiguities": [String]()])
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: Date())
        let group = try ParsingCandidateValidator.decode(data, source: source, accounts: [])
        let candidate = try #require(group.candidates.first)
        #expect(candidate.transactionDescription == "鳕鱼堡套餐")
        #expect(candidate.merchantOrLocation == "麦当劳")
        #expect(candidate.actualAmountCents == -650)
        #expect(candidate.category == .meal)
        // Re-validation before persistence keeps the same normalized values.
        let rechecked = try PendingCandidateSafety.validate(group, source: source, accounts: [])
        #expect(rechecked.candidates.first?.transactionDescription == "鳕鱼堡套餐")
        #expect(rechecked.candidates.first?.merchantOrLocation == "麦当劳")
    }
}
