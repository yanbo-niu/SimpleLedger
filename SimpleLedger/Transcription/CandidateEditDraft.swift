import Foundation

/// A value draft never enters the formal ledger, including when a sheet closes.
struct CandidateEditDraft: Identifiable {
    var id: UUID
    var date: Date?
    var type: TransactionType?
    var category: TransactionCategory?
    var description: String
    var actualAmountText: String
    var paymentMethod: PaymentMethod?
    var movementDrafts: [ManualMovementDraft]
    var merchantOrLocation: String
    var notes: String
    var sourceExcerpt: String
    var resolvesAmbiguities = false
    var ambiguities: [String]
    /// 3.0: the amounts' currency; nil for a pre-3.0 SGD candidate.
    private(set) var currency: String?
    /// 提示词 1.0: a 兑换／转账's receiving currency when it differs.
    private(set) var secondCurrency: String?

    init(candidate: ParsedTransactionCandidate) {
        id = candidate.id
        date = candidate.transactionDate
        type = candidate.type
        category = candidate.category
        description = candidate.transactionDescription
        actualAmountText = candidate.actualAmountCents.map { Money.formatted($0) } ?? ""
        paymentMethod = candidate.paymentMethod
        movementDrafts = candidate.movements.map {
            ManualMovementDraft(accountID: $0.accountID,
                                amountText: $0.deltaCents.map { Money.formatted($0) } ?? "")
        }
        merchantOrLocation = candidate.merchantOrLocation ?? ""
        notes = candidate.notes ?? ""
        sourceExcerpt = candidate.sourceExcerpt
        ambiguities = candidate.ambiguities
        currency = candidate.currency
        secondCurrency = candidate.secondCurrency
    }

    init(source: RawEntrySourceSnapshot) {
        id = UUID()
        date = nil
        type = nil
        category = nil
        description = ""
        actualAmountText = ""
        paymentMethod = nil
        movementDrafts = []
        merchantOrLocation = ""
        notes = ""
        sourceExcerpt = String(source.originalText.unicodeScalars.prefix(4000))
        ambiguities = []
        // 3.0: a candidate added by hand uses the memo location's currency.
        currency = LocationTable.location(source.locationCode)?.defaultCurrency ?? CurrencyTable.legacyCode
    }

    /// 3.0: choosing a currency answers the AI's currency doubt.
    mutating func setCurrency(_ code: String) {
        guard currency != nil, CurrencyTable.currency(code) != nil, code != currency else { return }
        currency = code
        ambiguities.removeAll { CandidateIssueText.currencyDoubts.contains($0) }
    }

    /// 提示词 1.0: the receiving end's currency of a 兑换／转账.
    mutating func setSecondCurrency(_ code: String) {
        guard let currency, CurrencyTable.currency(code) != nil else { return }
        secondCurrency = code == currency ? nil : code
        ambiguities.removeAll { CandidateIssueText.currencyDoubts.contains($0) }
    }

    /// The currency of movement `index` (a 兑换／转账's receiving end may differ).
    func currency(ofMovement index: Int) -> String {
        let main = currency ?? CurrencyTable.legacyCode
        return index == 1 && type == .internalTransfer ? (secondCurrency ?? main) : main
    }

    /// 提示词 1.0: switching a 3.0 candidate to 兑换／转账 or 资金往来 sets what
    /// those need (no personal amount or category; two ends for a transfer).
    mutating func applyTypeRules() {
        guard currency != nil else { return }
        switch type {
        case .internalTransfer:
            category = nil
            actualAmountText = "0.00"
            paymentMethod = .sgdAccount
            while movementDrafts.count < 2 { movementDrafts.append(ManualMovementDraft()) }
        case .nonPersonalPayment:
            category = nil
            actualAmountText = "0.00"
            secondCurrency = nil
            if movementDrafts.count > 1 { movementDrafts = Array(movementDrafts.prefix(1)) }
        case .personalExpense, .personalIncome:
            secondCurrency = nil
            if actualAmountText == "0.00" { actualAmountText = "" }
        default:
            secondCurrency = nil
        }
    }

    mutating func selectPayment(_ method: PaymentMethod?) {
        guard paymentMethod != method else { return }
        paymentMethod = method
        // Explicitly leaving an account channel discards its suggestions.
        // Switching back never restores hidden previous account changes.
        if method != .sgdAccount { movementDrafts = [] }
    }

    func candidate(preserving reasons: [String]) throws -> ParsedTransactionCandidate {
        func optional(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        func amount(_ text: String) throws -> Int64? {
            try optional(text).map { try Money.parseSigned($0, currency: currency ?? CurrencyTable.legacyCode) }
        }
        let actual = try amount(actualAmountText)
        let basis: CandidateAmountBasis = currency != nil ? (actual == nil ? .unknown : .sgd) : paymentMethod == .rmb
            ? (actual == nil ? .missingSGDEquivalent : .explicitSGDEquivalent)
            : (actual == nil ? .unknown : .sgd)
        return ParsedTransactionCandidate(
            id: id, transactionDate: date, type: type, category: category,
            transactionDescription: description.trimmingCharacters(in: .whitespacesAndNewlines),
            actualAmountCents: actual, amountBasis: basis, paymentMethod: paymentMethod,
            movements: try movementDrafts.enumerated().map { index, movement in
                let value = try optional(movement.amountText).map {
                    try Money.parseSigned($0, currency: currency(ofMovement: index))
                }
                return ParsedAccountMovement(accountID: movement.accountID, deltaCents: value)
            }, merchantOrLocation: optional(merchantOrLocation), notes: optional(notes),
            sourceExcerpt: sourceExcerpt, ambiguities: resolvesAmbiguities ? [] : reasons,
            currency: currency,
            secondCurrency: type == .internalTransfer && movementDrafts.count == 2 ? secondCurrency : nil)
    }
}
