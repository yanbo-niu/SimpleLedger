import Foundation

/// Local review has no network/input-size/account-name limits. Structural
/// inconsistencies are rejected; unknown values remain nil and block approval.
enum CandidateReviewValidation {
    static func validate(_ candidate: ParsedTransactionCandidate, source: RawEntrySourceSnapshot,
                         accountIDs: Set<UUID>) throws -> ParsedTransactionCandidate {
        // Field checks below are recomputed from the current values every time.
        // Their stored copies are dropped first, so a filled-in field clears its
        // own reminder instead of blocking until "已解决" is ticked (2.3).
        var issues = candidate.ambiguities.filter { !CandidateIssueText.isFieldCheck($0) }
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
        // 3.0: a candidate with a currency is a personal expense or income,
        // or (提示词 1.0) a 兑换／转账 or a 资金往来; a balance adjustment is
        // recorded by hand. Only a 兑换／转账 may have a second currency.
        let hasCurrency = candidate.currency != nil
        let isTransfer = hasCurrency && candidate.type == .internalTransfer
        if hasCurrency {
            guard CurrencyTable.currency(candidate.currency!) != nil, candidate.paymentMethod != .rmb,
                  candidate.type != .balanceAdjustment,
                  candidate.secondCurrency == nil || (isTransfer && candidate.movements.count == 2
                      && CurrencyTable.currency(candidate.secondCurrency!) != nil
                      && candidate.secondCurrency != candidate.currency)
            else { throw CandidateReviewError.invalidCandidate }
        } else {
            guard candidate.secondCurrency == nil else { throw CandidateReviewError.invalidCandidate }
        }
        require(candidate.transactionDate != nil, "请明确交易日期。")
        require(candidate.type != nil, hasCurrency ? CandidateIssueText.needsType : "请明确个人收支或资金往来的性质。")
        require(!candidate.transactionDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "请填写交易描述。")
        require(candidate.actualAmountCents != nil,
                hasCurrency ? CandidateIssueText.needsAmount : "请补充明确的实际个人收支 SGD 金额。")
        if !hasCurrency, candidate.amountBasis == .unknown || candidate.amountBasis == .missingSGDEquivalent {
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
                guard accountIDs.contains(id), isTransfer || seen.insert(id).inserted else {
                    throw FinancialError.invalidMovements
                }
            }
            if isTransfer { continue }
            require(movement.accountID != nil,
                    hasCurrency ? CandidateIssueText.needsAccount : "请确认账户变化对应的真实 SGD 账户。")
            require(movement.deltaCents != nil,
                    hasCurrency ? CandidateIssueText.needsAccountAmount : "请补充 SGD 账户变化金额。")
        }
        if isTransfer {
            // Sending end first (decreases), receiving end second (increases);
            // one amount may wait after approval (待补充) but not both.
            require(candidate.movements.count == 2 && candidate.movements.allSatisfy { $0.accountID != nil },
                    CandidateIssueText.needsTransferEnds)
            require(candidate.movements.contains { $0.deltaCents != nil }, CandidateIssueText.needsTransferAmount)
            if let sent = candidate.movements.first?.deltaCents, sent >= 0 { throw CandidateReviewError.invalidCandidate }
            if candidate.movements.count == 2, let received = candidate.movements[1].deltaCents, received <= 0 {
                throw CandidateReviewError.invalidCandidate
            }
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
            require(!candidate.movements.isEmpty,
                    hasCurrency ? CandidateIssueText.needsAccountChoice : "请确认 SGD 账户及其变化建议。")
        case nil:
            guard candidate.movements.allSatisfy({ $0.accountID == nil }) else { throw FinancialError.invalidPaymentMethod }
        }
        switch candidate.type {
        case .internalTransfer where isTransfer:
            break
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
            sourceExcerpt: candidate.sourceExcerpt, ambiguities: issues.filter { distinct.insert($0).inserted },
            currency: candidate.currency, secondCurrency: candidate.secondCurrency)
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

/// Local, app-written reminder texts (never matched against user text or AI
/// prose). Field checks describe a missing/inconsistent value and are always
/// recomputed by `CandidateReviewValidation`; every other text is a doubt the
/// user must explicitly acknowledge.
enum CandidateIssueText {
    static let checkAmount = "请核对金额和币种是否正确。"
    static let checkNature = "请确认这笔是个人收支还是资金往来。"

    // 3.0: field checks for candidates with a currency (no "SGD" wording).
    static let needsType = "请明确是支出还是收入。"
    static let needsAmount = "请补充明确的金额。"
    static let needsAccount = "请确认账户。"
    static let needsAccountAmount = "请补充账户变化金额。"
    static let needsAccountChoice = "请确认账户及其变化建议。"
    // 3.0 doubts (stored once written; append new ones, never reword).
    static let currencyAmbiguous = "原文的币种符号可能指不同币种（如“¥”“$”），请确认币种。"
    static let currencyUnverified = "原文里没找到 AI 说的币种，请确认币种。"
    static let recordTransferManually = "取现、转账、换汇或替别人付钱，请到账户页「兑换／转账」手动记；这一笔不入账，可以删掉。"
    static let cashLacksCurrency = "所选账户里没有这个币种，请先记一笔兑换，或换一个账户。"
    static let singleCurrencyAccount = "交通卡和“其他”账户只有一个币种，请换一个账户，或改币种。"
    static let currencyDoubts: Set<String> = [currencyAmbiguous, currencyUnverified]
    // 提示词 1.0 (2026-12-06, 用户确认). Append only, never reword.
    static let directionGuessed = "收支方向是推测的（先按支出记），请核对；如果是收入，请改成收入。"
    static let recordAdjustmentManually = "余额调整请到账户页手动记；这一笔不入账，可以删掉。"
    static let needsTransferEnds = "请补齐转出和转入两个账户。"
    static let needsTransferAmount = "请至少填写转出或转入一边的金额。"

    static let fieldChecks: Set<String> = [
        "请明确交易日期。",
        "请明确个人收支或资金往来的性质。",
        "请填写交易描述。",
        "请补充明确的实际个人收支 SGD 金额。",
        "请确认金额和币种；人民币消费须提供 SGD 等值。",
        "请提供明确的 SGD 等值，不能自动换汇。",
        "请确认金额、币种及收支性质。",
        "请确认个人收支分类。",
        "请确认账户变化对应的真实 SGD 账户。",
        "请补充 SGD 账户变化金额。",
        "请确认 SGD 账户及其变化建议。",
        "内部转账需要两个 SGD 账户的变化。",
        "内部转账需要补齐两个 SGD 账户的变化。",
        "请补充余额调整的 SGD 账户及明确变化金额。",
        "转账两边金额需要一正一负且相等，请核对。",
        checkNature,
        needsType, needsAmount, needsAccount, needsAccountAmount, needsAccountChoice,
        needsTransferEnds, needsTransferAmount
    ]

    static func isFieldCheck(_ text: String) -> Bool { fieldChecks.contains(text) }

    /// Short field name for the card's "还差 N 项：日期、金额" line.
    static func fieldName(_ text: String) -> String {
        switch text {
        case "请明确交易日期。": "日期"
        case "请明确个人收支或资金往来的性质。", checkNature, needsType: "收支性质"
        case "请填写交易描述。": "名称"
        case "请确认个人收支分类。": "分类"
        case "请确认账户变化对应的真实 SGD 账户。", "请确认 SGD 账户及其变化建议。", needsAccount, needsAccountChoice: "账户"
        case "请补充 SGD 账户变化金额。", needsAccountAmount: "账户变化金额"
        case needsTransferAmount: "转账金额"
        case "内部转账需要两个 SGD 账户的变化。", "内部转账需要补齐两个 SGD 账户的变化。",
             "转账两边金额需要一正一负且相等，请核对。", needsTransferEnds: "转账两边账户"
        case "请补充余额调整的 SGD 账户及明确变化金额。": "调整的账户"
        default: "金额"
        }
    }
}
