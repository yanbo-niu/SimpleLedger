import Foundation

/// 3.6 (用户批准 2026-12-22): finds ledger records by content, merchant／place
/// or amount, over all dates. Every word must match somewhere in the record.
/// Display only: nothing is added up.
enum LedgerSearch {
    /// More than this is a query to narrow, not a list to read.
    static let limit = 200

    struct Result {
        var records: [LedgerTransaction] = []
        var total = 0
    }

    /// `records` in ledger order (newest first); that order is kept.
    static func find(_ query: String, in records: [LedgerTransaction], currencies: [UUID: String]) -> Result {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return Result() }
        let found = records.filter { record in
            words.allSatisfy { matches($0, record, currencies) }
        }
        return Result(records: Array(found.prefix(limit)), total: found.count)
    }

    private static func matches(_ word: String, _ record: LedgerTransaction, _ currencies: [UUID: String]) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        if record.transactionDescription.range(of: word, options: options) != nil { return true }
        if record.merchantOrLocation?.range(of: word, options: options) != nil { return true }
        guard let number = number(word) else { return false }
        return amounts(record, currencies).contains { amount in
            // "12" finds 12.00–12.99, "12.5" finds 12.50–12.59.
            number.contains(".") ? amount.hasPrefix(number) : amount == number || amount.hasPrefix(number + ".")
        }
    }

    /// "1,480.5" → "1480.5"; nil when the word is not a plain amount.
    private static func number(_ word: String) -> String? {
        let half = word.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? word
        let text = half.filter { $0 != "," }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, !whole.isEmpty, parts.count <= 2,
              text.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }) else { return nil }
        return text
    }

    /// What was spent or received, and what each account was charged.
    private static func amounts(_ record: LedgerTransaction, _ currencies: [UUID: String]) -> [String] {
        var result = [Money.unsignedFormatted(record.amountCents, currency: record.currencyCode)]
        if let actual = record.actualAmountCents, actual != 0 {
            result.append(Money.unsignedFormatted(actual, currency: record.currencyCode))
        }
        for (account, cents) in [(record.movement1AccountID, record.movement1DeltaCents),
                                 (record.movement2AccountID, record.movement2DeltaCents)] {
            guard let account, let cents else { continue }
            result.append(Money.unsignedFormatted(cents, currency: currencies[account] ?? record.currencyCode))
        }
        return result
    }
}
