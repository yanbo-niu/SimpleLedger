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
    /// Only these stored doubts were answered (Beta 版 asks one at a time).
    var settledDoubts: Set<String> = []
    /// 3.16: doubts this change brings up (an account without the currency).
    var newDoubts: [String] = []
    var ambiguities: [String]
    /// 3.0: the amounts' currency; nil for a pre-3.0 SGD candidate.
    private(set) var currency: String?
    /// 提示词 1.0: a 兑换／转账's receiving currency when it differs. 3.2: a
    /// personal record's one account change in the account's own currency.
    private(set) var secondCurrency: String?

    init(candidate: ParsedTransactionCandidate) {
        id = candidate.id
        date = candidate.transactionDate
        type = candidate.type
        category = candidate.category
        description = candidate.transactionDescription
        actualAmountText = candidate.actualAmountCents.map {
            Money.formatted($0, currency: candidate.currency ?? CurrencyTable.legacyCode)
        } ?? ""
        paymentMethod = candidate.paymentMethod
        movementDrafts = candidate.movements.enumerated().map { index, movement in
            ManualMovementDraft(accountID: movement.accountID, amountText: movement.deltaCents.map {
                Money.formatted($0, currency: candidate.currency(ofMovement: index))
            } ?? "")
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
        guard currency != nil, CurrencyTable.currency(code) != nil || OutsideCurrencyTable.contains(code),
              code != currency else { return }
        currency = code
        ambiguities.removeAll { CandidateIssueText.currencyDoubts.contains($0) }
    }

    /// 提示词 1.0: the receiving end's currency of a 兑换／转账.
    mutating func setSecondCurrency(_ code: String) {
        guard let currency, CurrencyTable.currency(code) != nil else { return }
        secondCurrency = code == currency ? nil : code
        ambiguities.removeAll { CandidateIssueText.currencyDoubts.contains($0) }
    }

    private var isPersonal: Bool { type == .personalExpense || type == .personalIncome }

    /// 3.2: the one account change is in the account's own, different currency.
    var hasCrossCurrencyMovement: Bool {
        currency != nil && secondCurrency != nil && isPersonal && movementDrafts.count == 1
    }

    /// The currency of movement `index` (a 兑换／转账's receiving end, or 3.2 a
    /// personal record's cross-currency change, may differ).
    func currency(ofMovement index: Int) -> String {
        let main = currency ?? CurrencyTable.legacyCode
        if index == 1 && type == .internalTransfer { return secondCurrency ?? main }
        if index == 0 && hasCrossCurrencyMovement { return secondCurrency ?? main }
        return main
    }

    /// 3.2 (用户 2026-12-17): a personal record's one account change follows
    /// the chosen account. The account holds the record's currency → the
    /// change is in that currency; otherwise a bank card, transport card or
    /// "other" account changes in its own currency (empty amount = 待补充
    /// after approval). Cash keeps the record's currency (spending is refused,
    /// income adds the line). An amount is never carried across currencies.
    /// Accounts not loaded yet change nothing.
    mutating func syncAccountCurrency(groups: [AccountGroupSnapshot]) {
        guard let currency, type != .internalTransfer else { return }
        var target: String?
        if isPersonal, movementDrafts.count == 1, let id = movementDrafts[0].accountID {
            guard let group = groups.first(where: { $0.id == id }) else { return }
            if !group.lines.contains(where: { $0.currency == currency }) {
                target = AccountLineResolver.chargeLine(of: group)?.currency
            }
        }
        guard target != secondCurrency else { return }
        if !movementDrafts.isEmpty { movementDrafts[0].amountText = "" }
        secondCurrency = target
        if target != nil { ambiguities.removeAll { CandidateIssueText.accountCurrencyDoubts.contains($0) } }
    }

    /// 提示词 1.0: switching a 3.0 candidate to 兑换／转账 or 资金往来 sets what
    /// those need (no personal amount or category; two ends for a transfer).
    mutating func applyTypeRules() {
        guard currency != nil else { return }
        // 3.15: an outside currency is for spending (or income) only.
        if type == .internalTransfer || type == .nonPersonalPayment, OutsideCurrencyTable.contains(currency) {
            currency = secondCurrency ?? CurrencyTable.legacyCode
            secondCurrency = nil
            for index in movementDrafts.indices { movementDrafts[index].amountText = "" }
        }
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
            secondCurrency: type == .internalTransfer && movementDrafts.count == 2 || hasCrossCurrencyMovement
                ? secondCurrency : nil)
    }
}
