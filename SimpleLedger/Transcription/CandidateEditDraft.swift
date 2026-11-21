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
            movements: try movementDrafts.map {
                ParsedAccountMovement(accountID: $0.accountID, deltaCents: try amount($0.amountText))
            }, merchantOrLocation: optional(merchantOrLocation), notes: optional(notes),
            sourceExcerpt: sourceExcerpt, ambiguities: resolvesAmbiguities ? [] : reasons,
            currency: currency)
    }
}
