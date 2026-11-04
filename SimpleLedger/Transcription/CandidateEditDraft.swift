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

    init(candidate: ParsedTransactionCandidate) {
        id = candidate.id
        date = candidate.transactionDate
        type = candidate.type
        category = candidate.category
        description = candidate.transactionDescription
        actualAmountText = candidate.actualAmountCents.map { SGDAmount.formatted($0) } ?? ""
        paymentMethod = candidate.paymentMethod
        movementDrafts = candidate.movements.map {
            ManualMovementDraft(accountID: $0.accountID,
                                amountText: $0.deltaCents.map { SGDAmount.formatted($0) } ?? "")
        }
        merchantOrLocation = candidate.merchantOrLocation ?? ""
        notes = candidate.notes ?? ""
        sourceExcerpt = candidate.sourceExcerpt
        ambiguities = candidate.ambiguities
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
            try optional(text).map { try SGDAmount.parseSigned($0) }
        }
        let actual = try amount(actualAmountText)
        let basis: CandidateAmountBasis = paymentMethod == .rmb
            ? (actual == nil ? .missingSGDEquivalent : .explicitSGDEquivalent)
            : (actual == nil ? .unknown : .sgd)
        return ParsedTransactionCandidate(
            id: id, transactionDate: date, type: type, category: category,
            transactionDescription: description.trimmingCharacters(in: .whitespacesAndNewlines),
            actualAmountCents: actual, amountBasis: basis, paymentMethod: paymentMethod,
            movements: try movementDrafts.map {
                ParsedAccountMovement(accountID: $0.accountID, deltaCents: try amount($0.amountText))
            }, merchantOrLocation: optional(merchantOrLocation), notes: optional(notes),
            sourceExcerpt: sourceExcerpt, ambiguities: resolvesAmbiguities ? [] : reasons)
    }
}

/// Local review has no network/input-size/account-name limits. Structural
/// inconsistencies are rejected; unknown values remain nil and block approval.
enum CandidateReviewValidation {
    static func validate(_ candidate: ParsedTransactionCandidate, source: RawEntrySourceSnapshot,
                         accountIDs: Set<UUID>) throws -> ParsedTransactionCandidate {
        var issues = candidate.ambiguities
        func require(_ condition: Bool, _ message: String) {
            if !condition { issues.append(message) }
        }
        guard !candidate.sourceExcerpt.isEmpty, source.originalText.contains(candidate.sourceExcerpt),
              candidate.movements.count <= 2 else { throw CandidateReviewError.invalidCandidate }
        if let date = candidate.transactionDate {
            guard date.timeIntervalSinceReferenceDate.isFinite,
                  (1...9999).contains(ParsingContract.calendar.component(.year, from: date)),
                  ParsingContract.calendar.component(.era, from: date) == 1 else {
                throw CandidateReviewError.invalidCandidate
            }
        }
        require(candidate.transactionDate != nil, "请明确交易日期。")
        require(candidate.type != nil, "请明确个人收支或资金往来的性质。")
        require(!candidate.transactionDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "请填写交易描述。")
        require(candidate.actualAmountCents != nil, "请补充明确的实际个人收支 SGD 金额。")
        if candidate.amountBasis == .unknown || candidate.amountBasis == .missingSGDEquivalent {
            guard candidate.actualAmountCents == nil else { throw CandidateReviewError.invalidCandidate }
            require(false, "请确认金额和币种；人民币消费须提供 SGD 等值。")
        }
        if let actual = candidate.actualAmountCents {
            guard actual != Int64.min else { throw FinancialError.overflow }
            switch candidate.type {
            case .personalExpense: guard actual < 0 else { throw CandidateReviewError.invalidCandidate }
            case .personalIncome: guard actual > 0 else { throw CandidateReviewError.invalidCandidate }
            case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
                guard actual == 0 else { throw CandidateReviewError.invalidCandidate }
            case nil: break
            }
            if actual == 0 {
                guard candidate.category == nil else { throw CandidateReviewError.invalidCandidate }
            } else {
                require(candidate.category != nil, "请确认个人收支分类。")
                if let category = candidate.category {
                    let allowed = actual < 0 ? TransactionCategory.expenseCategories : TransactionCategory.incomeCategories
                    guard allowed.contains(category) else { throw CandidateReviewError.invalidCandidate }
                }
            }
        }
        if let category = candidate.category {
            switch candidate.type {
            case .personalExpense:
                guard TransactionCategory.expenseCategories.contains(category) else { throw CandidateReviewError.invalidCandidate }
            case .personalIncome:
                guard TransactionCategory.incomeCategories.contains(category) else { throw CandidateReviewError.invalidCandidate }
            case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
                throw CandidateReviewError.invalidCandidate
            case nil: break
            }
        }
        var seen: Set<UUID> = []
        for movement in candidate.movements {
            if let id = movement.accountID {
                guard accountIDs.contains(id), seen.insert(id).inserted else { throw FinancialError.invalidMovements }
            }
            require(movement.accountID != nil, "请确认账户变化对应的真实 SGD 账户。")
            require(movement.deltaCents != nil, "请补充 SGD 账户变化金额。")
        }
        switch candidate.paymentMethod {
        case .rmb:
            guard candidate.movements.isEmpty,
                  candidate.type == nil || candidate.type == .personalExpense,
                  candidate.amountBasis == .explicitSGDEquivalent || candidate.amountBasis == .missingSGDEquivalent,
                  candidate.actualAmountCents == nil || candidate.actualAmountCents! < 0 else {
                throw FinancialError.invalidPaymentMethod
            }
        case .sgdAccount:
            require(!candidate.movements.isEmpty, "请确认 SGD 账户及其变化建议。")
        case nil:
            guard candidate.movements.allSatisfy({ $0.accountID == nil }) else { throw FinancialError.invalidPaymentMethod }
        }
        switch candidate.type {
        case .internalTransfer:
            require(candidate.movements.count == 2, "内部转账需要两个 SGD 账户的变化。")
            let deltas = candidate.movements.compactMap(\.deltaCents)
            if candidate.movements.count == 2, deltas.count == 2 {
                guard deltas.contains(where: { $0 < 0 }), deltas.contains(where: { $0 > 0 }),
                      try FinancialEngine.checkedSum(deltas) == 0 else { throw CandidateReviewError.invalidCandidate }
            }
        case .nonPersonalPayment, .balanceAdjustment:
            guard candidate.movements.count <= 1 else { throw FinancialError.invalidMovements }
            if candidate.type == .balanceAdjustment {
                require(candidate.movements.count == 1, "请补充余额调整的 SGD 账户及明确变化金额。")
            }
            if let delta = candidate.movements.first?.deltaCents, delta == 0 { throw CandidateReviewError.invalidCandidate }
        default: break
        }
        var distinct: Set<String> = []
        return ParsedTransactionCandidate(
            id: candidate.id, transactionDate: candidate.transactionDate.map { ParsingContract.calendar.startOfDay(for: $0) },
            type: candidate.type, category: candidate.category, transactionDescription: candidate.transactionDescription,
            actualAmountCents: candidate.actualAmountCents, amountBasis: candidate.amountBasis,
            paymentMethod: candidate.paymentMethod, movements: candidate.movements,
            merchantOrLocation: candidate.merchantOrLocation, notes: candidate.notes,
            sourceExcerpt: candidate.sourceExcerpt, ambiguities: issues.filter { distinct.insert($0).inserted })
    }

    static func financials(_ candidate: ParsedTransactionCandidate) throws -> TransactionFinancials {
        guard candidate.ambiguities.isEmpty, candidate.transactionDate != nil, candidate.type != nil,
              let actual = candidate.actualAmountCents else { throw CandidateReviewError.unresolved }
        let values = TransactionFinancials(actualAmountCents: actual, movements: try candidate.movements.map {
            guard let account = $0.accountID, let delta = $0.deltaCents else { throw CandidateReviewError.unresolved }
            return AccountMovement(accountID: account, deltaCents: delta)
        }, paymentMethod: candidate.paymentMethod)
        try FinancialEngine.validateStructure(values)
        return values
    }
}
