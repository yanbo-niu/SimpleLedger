import Foundation

/// 3.0 "模型只摘、代码来判" (PROPOSAL 3.5 / 3.14, 用户 2026-11-21). The model
/// only reports the currency word it saw; this code decides each candidate's
/// currency on its own, never borrowing another candidate's:
/// 1. a currency word or symbol the model quoted, found verbatim in the
///    original text and naming exactly one currency;
/// 2. a cash account holding a single currency (bank cards are never used
///    to infer: a foreign charge goes to 待补充 instead);
/// 3. the memo location's default currency.
/// An ambiguous symbol ("¥", "$") that fits the memo location's default
/// currency is that currency (提示词 1.0, 2026-12-06, 用户确认: "$" saved in
/// Singapore is SGD, "¥" saved in Japan is JPY); one that does not fit, or a
/// currency the model claims without any matching word, keeps the fallback
/// but asks the user to confirm.
/// 修改这里的币种规则时，同步更新 AI 记账说明（`AIBookkeepingGuide`）。
enum CandidateCurrencyDecision {
    struct Result: Equatable {
        let currency: String
        let doubt: String?
    }

    static func decide(statedCurrency: String?, currencyText: String?, originalText: String,
                       account: ParsingAccount?, location: String) -> Result {
        let fallback = fallbackCurrency(account: account, location: location)
        let quoted = currencyText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !quoted.isEmpty {
            guard originalText.range(of: quoted, options: [.caseInsensitive]) != nil else {
                return Result(currency: fallback, doubt: CandidateIssueText.currencyUnverified)
            }
            switch CurrencyMentions.classify(quoted) {
            case let .currency(code)?: return Result(currency: code, doubt: nil)
            case let .ambiguous(symbol)?:
                if let local = LocationTable.location(location)?.defaultCurrency,
                   symbolFits(symbol, currency: local) {
                    return Result(currency: local, doubt: nil)
                }
                return Result(currency: fallback, doubt: CandidateIssueText.currencyAmbiguous)
            case nil: break // e.g. "元"／"块": no currency named
            }
        }
        if let stated = statedCurrency, stated != fallback {
            // The model named a currency without quoting where it saw it.
            return Result(currency: fallback, doubt: CandidateIssueText.currencyUnverified)
        }
        return Result(currency: fallback, doubt: nil)
    }

    /// Whether an ambiguous symbol can stand for this currency, read from the
    /// currency table: "¥"／"￥" for a currency whose symbol is "¥"; "$"／"＄"
    /// for one whose symbol ends in "$" (S$, NT$).
    static func symbolFits(_ symbol: String, currency code: String) -> Bool {
        guard let currency = CurrencyTable.currency(code) else { return false }
        let plain = symbol.replacingOccurrences(of: "￥", with: "¥").replacingOccurrences(of: "＄", with: "$")
        return plain == "$" ? currency.symbol.hasSuffix("$") : currency.symbol == plain
    }

    static func fallbackCurrency(account: ParsingAccount?, location: String) -> String {
        if let account, account.type == .cash, account.currencies.count == 1 { return account.currencies[0] }
        return LocationTable.location(location)?.defaultCurrency ?? CurrencyTable.legacyCode
    }
}
