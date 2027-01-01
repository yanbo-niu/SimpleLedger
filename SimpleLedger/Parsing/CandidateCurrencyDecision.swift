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
/// 3.16 (用户 2027-01-02): when no currency is written and the account does not
/// hold the fallback ("小明微信给了我20" in Singapore, 微信 holds CNY), it asks too.
/// 修改这里的币种规则时，同步更新 AI 记账说明（`AIBookkeepingGuide`）。
enum CandidateCurrencyDecision {
    struct Result: Equatable {
        let currency: String
        let doubt: String?
    }

    static func decide(statedCurrency: String?, currencyText: String?, originalText: String,
                       account: ParsingAccount?, location: String, records: Int = 1) -> Result {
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
        let isHeld = account.map { $0.currencies.contains(fallback) } ?? true
        let isClear = isHeld || isWritten(fallback, in: originalText, records: records)
        return Result(currency: fallback, doubt: isClear ? nil : CandidateIssueText.currencyMissing)
    }

    /// 3.16: the note itself names this currency although the AI left it out.
    /// With several records it cannot be told which of them a word belongs to,
    /// so fewer words than records counts as not written.
    static func isWritten(_ code: String, in text: String, records: Int) -> Bool {
        let found = CurrencyMentions.scan(text)
        return found.count >= records && found.contains {
            switch $0 {
            case .currency(let named): named == code
            case .ambiguous(let symbol): symbolFits(symbol, currency: code)
            }
        }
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
