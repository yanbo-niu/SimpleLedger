import Foundation

/// What a record does to the accounts, in words (Beta 版): "不算你的支出，DBS 减少
/// SGD 12.00". Shared by the card, 已记 and the ledger. Presentation only.
enum ChatMovementText {
    struct Change: Equatable {
        let account: String
        /// nil: not filled in yet.
        let cents: Int64?
        let currency: String
    }

    static func lines(_ changes: [Change], type: TransactionType?, actual: Int64?) -> [String] {
        guard !changes.isEmpty else { return [] }
        let comma = AppText.comma
        switch type {
        case .internalTransfer?:
            // The same sum on both sides is already the record's own amount.
            let isPlain = changes.count == 2 && changes[0].currency == changes[1].currency
                && changes.allSatisfy { $0.cents != nil } && changes[0].cents?.magnitude == changes[1].cents?.magnitude
            return [(changes.map { text($0, showsAmount: !isPlain) } + [String(localized: "不算支出")]).joined(separator: comma)]
        case .balanceAdjustment?:
            return [(changes.map { text($0) } + [String(localized: "不算收支")]).joined(separator: comma)]
        default:
            let sentence = changes.map { text($0) }.joined(separator: comma)
            guard actual == 0 else { return [sentence] }
            let isIncoming = changes.allSatisfy { ($0.cents ?? 0) > 0 }
            return [(isIncoming ? String(localized: "不算你的收入") : String(localized: "不算你的支出")) + comma + sentence]
        }
    }

    static func text(_ change: Change, showsAmount: Bool = true) -> String {
        let name = change.account
        guard let cents = change.cents else { return String(localized: "\(name) 的金额未补充") }
        guard showsAmount else {
            return cents < 0 ? String(localized: "\(name) 减少") : String(localized: "\(name) 增加")
        }
        let amount = AmountStyle.magnitude(cents, currency: change.currency)
        return cents < 0 ? String(localized: "\(name) 减少 \(amount)") : String(localized: "\(name) 增加 \(amount)")
    }

    static func changes(of candidate: ParsedTransactionCandidate, names: [UUID: String]) -> [Change] {
        candidate.movements.enumerated().map { index, movement in
            Change(account: movement.accountID.map { names[$0] ?? String(localized: "账户不可用") } ?? String(localized: "账户待选择"),
                   cents: movement.deltaCents, currency: candidate.currency(ofMovement: index))
        }
    }
}
