import Foundation

/// Validates the same small schema sent to OpenAI, then checks local financial
/// invariants. No persistence, approval, balance calculation or text heuristics.
enum ParsingCandidateValidator {
    /// `requiresCurrency`: a live AI response must carry the 3.0 currency
    /// fields. Without it (stored pre-3.0 shapes, tests) a row without them is
    /// decoded with the pre-3.0 SGD rules.
    static func decode(_ data: Data, source: RawEntrySourceSnapshot,
                       accounts: [ParsingAccount], requiresCurrency: Bool = false) throws -> ParsedCandidateGroup {
        try ParsingContract.validateInput(source: source, accounts: accounts)
        guard data.count <= ParsingContract.maximumResponseBytes else { throw ParsingError.responseTooLarge }
        guard var json = try? JSONSerialization.jsonObject(with: data) else {
            throw ParsingError.invalidResponse
        }
        // The review-only summary is optional; absent, null or blank shows nothing.
        var summary: String?
        if var object = json as? [String: Any], var value = object.removeValue(forKey: "summary") {
            // 提示词 1.0: an over-long review note is cut, not a failed memo.
            if requiresCurrency, let text = value as? String {
                value = LenientCandidateJSON.cut(text, ParsingContract.maximumSummaryLength)
            }
            if let text = value as? String, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                summary = nil
            } else {
                try validateSchema(value, schema: ParsingContract.summarySchema)
                summary = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            json = object
        }
        // 3.0 currency fields are checked here and removed before the shared
        // schema check, so pre-3.0 shapes still validate.
        var currencyFields: [CurrencyFields?] = []
        if var object = json as? [String: Any], let rows = object["candidates"] as? [[String: Any]] {
            var stripped: [[String: Any]] = []
            for var row in rows {
                // 提示词 1.0: a live 3.0 row is tidied first, so one odd field
                // empties only itself instead of failing the whole memo.
                if requiresCurrency || row.keys.contains("currency") { row = LenientCandidateJSON.cleanRow(row) }
                currencyFields.append(try Self.currencyFields(&row, required: requiresCurrency))
                stripped.append(row)
            }
            object["candidates"] = stripped
            if requiresCurrency, object.keys.contains("ambiguities") {
                object["ambiguities"] = LenientCandidateJSON.cleanTexts(object["ambiguities"])
            }
            json = object
        }
        // 3.15: a currency outside the table prices a purchase or income. Any
        // other use, and a word that is no currency, still fails this memo
        // (提示词 1.0, 用户确认); nothing is ever recorded in another currency.
        let types = ((json as? [String: Any])?["candidates"] as? [[String: Any]])?.map { $0["type"] as? String } ?? []
        for index in currencyFields.indices {
            guard var fields = currencyFields[index] else { continue }
            let type = index < types.count ? types[index] : nil
            let isPersonal = type == nil || type == TransactionType.personalExpense.rawValue
                || type == TransactionType.personalIncome.rawValue
            if !isPersonal, [fields.text, fields.toText].contains(where: { outsideCode($0, in: source) != nil }) {
                throw ParsingError.unsupportedCurrency
            }
            guard let quoted = fields.unsupported else { continue }
            // Quoted from the memo, or a currency code the model named outright.
            let isCode = quoted.count == 3 && quoted.allSatisfy { $0.isASCII && $0.isUppercase }
            guard isCode || source.originalText.range(of: quoted, options: .caseInsensitive) != nil else { continue }
            guard case let .currency(code)? = CurrencyMentions.classify(quoted) else { throw ParsingError.unsupportedCurrency }
            guard OutsideCurrencyTable.contains(code) else { continue }
            guard isPersonal, fields.stated == nil else { throw ParsingError.unsupportedCurrency }
            // A code without its word in the memo ("$100" read as USD) is asked.
            fields = CurrencyFields(stated: code, text: isCode ? CurrencyMentions.word(for: code, in: source.originalText) ?? fields.text : quoted,
                                    toStated: fields.toStated, toText: fields.toText)
            currencyFields[index] = fields
        }
        try validateSchema(json, schema: ParsingContract.schema)
        guard let root = json as? [String: Any], let rows = root["candidates"] as? [[String: Any]],
              let ambiguities = root["ambiguities"] as? [String] else { throw ParsingError.invalidResponse }
        // All candidates must validate; never return a partially decoded group.
        let candidates = try rows.enumerated().map { index, row in
            try candidate(row, source: source, accounts: accounts,
                          currencyFields: index < currencyFields.count ? currencyFields[index] : nil, records: rows.count)
        }
        return ParsedCandidateGroup(id: UUID(), source: source, candidates: candidates, ambiguities: ambiguities,
                                    summary: summary)
    }

    struct CurrencyFields {
        let stated: String?
        let text: String?
        /// 提示词 1.0: an exchange's receiving end, and a currency word outside the table.
        var toStated: String? = nil
        var toText: String? = nil
        var unsupported: String? = nil
    }

    private static func outsideCode(_ text: String?, in source: RawEntrySourceSnapshot) -> String? {
        guard let text, source.originalText.range(of: text, options: .caseInsensitive) != nil,
              case let .currency(code)? = CurrencyMentions.classify(text), OutsideCurrencyTable.contains(code) else { return nil }
        return code
    }

    /// Amounts are read with two decimals before the currency is known. nil:
    /// the currency has no such decimals, so the amount is asked instead.
    private static func rescaled(_ cents: Int64, to currency: String) -> Int64? {
        switch CurrencyTable.decimals(currency) {
        case 0: return cents % 100 == 0 ? cents / 100 : nil
        case 3:
            let (value, overflow) = cents.multipliedReportingOverflow(by: 10)
            return overflow ? nil : value
        default: return cents
        }
    }

    private static func currencyFields(_ row: inout [String: Any], required: Bool) throws -> CurrencyFields? {
        let hasCurrency = row.keys.contains("currency"), hasText = row.keys.contains("currencyText")
        guard hasCurrency || hasText else {
            if required { throw ParsingError.invalidResponse }
            return nil
        }
        guard hasCurrency && hasText else { throw ParsingError.invalidResponse }
        let stated = row.removeValue(forKey: "currency"), text = row.removeValue(forKey: "currencyText")
        try validateSchema(stated as Any, schema: ParsingContract.currencySchema)
        try validateSchema(text as Any, schema: ParsingContract.currencyTextSchema)
        // Optional (absent = null), so an older response shape still decodes.
        let toStated = row.removeValue(forKey: "toCurrency") ?? NSNull()
        let toText = row.removeValue(forKey: "toCurrencyText") ?? NSNull()
        let unsupported = row.removeValue(forKey: "unsupportedCurrencyText") ?? NSNull()
        try validateSchema(toStated, schema: ParsingContract.currencySchema)
        try validateSchema(toText, schema: ParsingContract.currencyTextSchema)
        try validateSchema(unsupported, schema: ParsingContract.currencyTextSchema)
        return CurrencyFields(stated: stated as? String, text: text as? String, toStated: toStated as? String,
                              toText: toText as? String, unsupported: unsupported as? String)
    }

    private static func candidate(_ row: [String: Any], source: RawEntrySourceSnapshot,
                                  accounts: [ParsingAccount],
                                  currencyFields: CurrencyFields?, records: Int) throws -> ParsedTransactionCandidate {
        let accountIDs = Set(accounts.map(\.id))
        guard let description = row["description"] as? String,
              var excerpt = row["sourceExcerpt"] as? String,
              let basisText = row["amountBasis"] as? String, let statedBasis = CandidateAmountBasis(rawValue: basisText),
              var issues = row["ambiguities"] as? [String],
              let movementRows = row["movements"] as? [[String: Any]] else { throw ParsingError.invalidCandidate }
        // Models other than OpenAI often paraphrase. A non-verbatim excerpt no
        // longer rejects the group: the full original (capped like a manually
        // added candidate) is kept as evidence. 2.9: no longer a review reminder
        // by itself; the full original is always shown next to the candidate.
        if !source.originalText.contains(excerpt) {
            excerpt = String(source.originalText.unicodeScalars.prefix(4000))
        }
        if let currencyFields {
            // 提示词 1.0: an unreadable or impossible date is the memo's saved day.
            let date = (row["transactionDate"] as? String).flatMap { try? parseDate($0) }
                ?? LedgerClock.day(of: source.createdAt)
            return try currencyCandidate(row, date: date, description: description, excerpt: excerpt,
                                         issues: issues, movementRows: movementRows, source: source,
                                         accounts: accounts, fields: currencyFields, records: records)
        }
        let date = try (row["transactionDate"] as? String).map { try parseDate($0) }
        var type = (row["type"] as? String).flatMap(TransactionType.init(rawValue:))
        var category = (row["category"] as? String).flatMap(TransactionCategory.init(rawValue:))
        let categoryOmitted = category == nil
        var method = (row["paymentMethod"] as? String).flatMap(PaymentMethod.init(rawValue:))
        var actual = try amount(row["actualAmount"])
        var basis = statedBasis

        // 2.3: an internally contradictory candidate no longer fails the whole
        // transcription. Where the intended value follows from the model's own
        // other fields (sign from type, account implies the account channel) it
        // is corrected; otherwise the field is cleared and the user is asked on
        // that candidate. Final approval still runs the unchanged strict checks.
        if actual == Int64.min {
            actual = nil
            issues.append(CandidateIssueText.checkAmount)
        }
        if actual != nil, basis == .missingSGDEquivalent || basis == .unknown {
            basis = method == .rmb ? .explicitSGDEquivalent : .sgd
            issues.append(CandidateIssueText.checkAmount)
        }

        var seen: Set<UUID> = []
        var movements = movementRows.map { movement -> ParsedAccountMovement in
            var id: UUID?
            if let text = movement["accountID"] as? String {
                if let value = UUID(uuidString: text), accountIDs.contains(value), seen.insert(value).inserted {
                    id = value
                }
            }
            let delta = try? amount(movement["deltaAmount"])
            return ParsedAccountMovement(accountID: id, deltaCents: delta ?? nil)
        }
        if movements.count > 2 { movements = Array(movements.prefix(2)) }

        if let value = actual {
            switch type {
            case .personalExpense where value > 0, .personalIncome where value < 0:
                actual = -value
            case .personalExpense where value == 0, .personalIncome where value == 0:
                type = nil
                issues.append(CandidateIssueText.checkNature)
            case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
                if value != 0 {
                    type = nil
                    issues.append(CandidateIssueText.checkNature)
                }
            default: break
            }
        }
        switch type {
        case .internalTransfer:
            if movements.count != 2 { issues.append(AppText.stored("内部转账需要补齐两个 SGD 账户的变化。")) }
            let deltas = movements.compactMap(\.deltaCents)
            if movements.count == 2 && deltas.count == 2 {
                let balanced = deltas.contains(where: { $0 < 0 }) && deltas.contains(where: { $0 > 0 })
                    && (try? FinancialEngine.checkedSum(deltas)) == 0
                if !balanced {
                    movements[1] = ParsedAccountMovement(accountID: movements[1].accountID, deltaCents: nil)
                    issues.append(AppText.stored("转账两边金额需要一正一负且相等，请核对。"))
                }
            }
        case .nonPersonalPayment, .balanceAdjustment:
            if movements.count > 1 {
                type = nil
                issues.append(CandidateIssueText.checkNature)
            } else {
                // A source omitted from a non-personal event is still optional.
                // An explicit balance adjustment necessarily needs its target.
                if movements.isEmpty && type == .balanceAdjustment {
                    issues.append(AppText.stored("请补充余额调整的 SGD 账户及明确变化金额。"))
                }
                if movements.first?.deltaCents == 0 {
                    movements[0] = ParsedAccountMovement(accountID: movements[0].accountID, deltaCents: nil)
                }
            }
        case .personalExpense, .personalIncome, nil: break
        }

        // A category must fit the direction; a mismatched one is dropped.
        if let value = category {
            let income: Bool?
            switch type {
            case .personalIncome: income = true
            case .personalExpense: income = false
            case nil: income = actual.flatMap { $0 > 0 ? true : ($0 < 0 ? false : nil) }
            default: income = nil
            }
            let allowed = income.map { $0 ? TransactionCategory.incomeCategories : TransactionCategory.expenseCategories }
            if actual == 0 || allowed.map({ !$0.contains(value) }) ?? (type != nil) { category = nil }
        }
        // 2.9: a category the model simply left out of an otherwise clear
        // personal expense/income falls back to 其他／其他收入 (editable later).
        // A contradictory category that was dropped above still asks the user.
        if categoryOmitted, let value = actual {
            if type == .personalExpense, value < 0 { category = .otherExpense }
            if type == .personalIncome, value > 0 { category = .otherIncome }
        }
        if let value = actual, value != 0, category == nil { issues.append(AppText.stored("请确认个人收支分类。")) }

        // Payment channel must agree with the movements and the direction.
        if method == nil && movements.contains(where: { $0.accountID != nil }) { method = .sgdAccount }
        if method == .rmb {
            let notExpense = (type != nil && type != .personalExpense) || (actual.map { $0 >= 0 } ?? false)
            if !movements.isEmpty || notExpense {
                method = movements.contains(where: { $0.accountID != nil }) ? .sgdAccount : nil
                issues.append(AppText.stored("支付方式与收支方向或账户变化不一致，请核对。"))
            } else if basis == .sgd || basis == .unknown {
                // Whether the number is already SGD is unclear: keep it, but ask.
                if actual != nil, basis == .sgd { issues.append(CandidateIssueText.checkAmount) }
                basis = actual == nil ? .missingSGDEquivalent : .explicitSGDEquivalent
            }
        }
        if method == .sgdAccount && movements.isEmpty { issues.append(AppText.stored("请确认 SGD 账户及其变化建议。")) }
        for movement in movements {
            if movement.accountID == nil { issues.append(AppText.stored("请确认账户变化对应的真实 SGD 账户。")) }
            if movement.deltaCents == nil { issues.append(AppText.stored("请补充 SGD 账户变化金额。")) }
        }

        if date == nil { issues.append(AppText.stored("请明确交易日期。")) }
        if type == nil { issues.append(AppText.stored("请明确个人收支或资金往来的性质。")) }
        if actual == nil { issues.append(AppText.stored("请补充明确的实际个人收支 SGD 金额。")) }
        if basis == .missingSGDEquivalent || basis == .unknown {
            issues.append(basis == .missingSGDEquivalent ? AppText.stored("请提供明确的 SGD 等值，不能自动换汇。") : AppText.stored("请确认金额、币种及收支性质。"))
        }

        // Short titles for new candidates only; no financial field is touched.
        let title = CandidateTitleNormalizer.normalize(
            title: description, merchant: row["merchantOrLocation"] as? String, category: category)

        return ParsedTransactionCandidate(
            id: UUID(), transactionDate: date, type: type, category: category,
            transactionDescription: title.title, actualAmountCents: actual,
            amountBasis: basis, paymentMethod: method, movements: movements,
            merchantOrLocation: title.merchant, notes: row["notes"] as? String,
            sourceExcerpt: excerpt, ambiguities: unique(issues)
        )
    }

    /// 3.0: a candidate with a currency. Accounts are account groups; the line
    /// is picked at approval. 提示词 1.0 (2026-12-06, 用户确认):
    /// - personal expense/income as before, but a missing date is the saved day,
    ///   a category of the wrong direction becomes 其他／其他收入, an account the
    ///   model could not name is 未指定, and an unclear direction is recorded as
    ///   an expense with a doubt to check;
    /// - 取现、互转、充值、兑换 are 兑换／转账 (`internalTransfer`, two ends, the
    ///   receiving end may be in another currency);
    /// - 替人付钱、朋友还钱 are 资金往来 (`nonPersonalPayment`, one account or 未指定);
    /// - a balance adjustment is still recorded by hand.
    private static func currencyCandidate(_ row: [String: Any], date: Date, description: String, excerpt: String,
                                          issues reported: [String], movementRows: [[String: Any]],
                                          source: RawEntrySourceSnapshot, accounts: [ParsingAccount],
                                          fields: CurrencyFields, records: Int) throws -> ParsedTransactionCandidate {
        var issues = reported
        var type = (row["type"] as? String).flatMap(TransactionType.init(rawValue:))
        var category = (row["category"] as? String).flatMap(TransactionCategory.init(rawValue:))
        var method = (row["paymentMethod"] as? String).flatMap(PaymentMethod.init(rawValue:))
        var actual = (try? amount(row["actualAmount"])) ?? nil
        if actual == Int64.min { actual = nil }
        let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A 兑换／转账 may name one account at both ends (its two currencies);
        // any other candidate names an account once.
        var seen: Set<UUID> = []
        var movements = movementRows.prefix(2).map { movement -> ParsedAccountMovement in
            var id: UUID?
            if let text = movement["accountID"] as? String, let value = UUID(uuidString: text),
               byID[value] != nil, type == .internalTransfer || seen.insert(value).inserted { id = value }
            var delta = (try? amount(movement["deltaAmount"])) ?? nil
            if delta == Int64.min { delta = nil }
            return ParsedAccountMovement(accountID: id, deltaCents: delta)
        }
        let title = CandidateTitleNormalizer.normalize(
            title: description, merchant: row["merchantOrLocation"] as? String,
            category: type == .personalExpense || type == .personalIncome ? category : nil)

        if type == .internalTransfer {
            return transferCandidate(row, date: date, title: title, excerpt: excerpt, issues: issues,
                                     movements: movements, source: source, byID: byID, fields: fields)
        }

        switch type {
        case .balanceAdjustment:
            type = nil
            actual = nil
            category = nil
            movements = []
            method = nil
            issues.append(CandidateIssueText.recordAdjustmentManually)
        case .nonPersonalPayment:
            // 资金往来: no personal amount; one account (or 未指定) changes.
            // 2026-12-09 (用户选修法 A): an amount with no account named is
            // kept on an account-less change (账户待选择) instead of being
            // dropped; an amount the model put in actualAmount moves there.
            let stray = actual.flatMap { $0 == 0 ? nil : $0 }
            actual = 0
            category = nil
            let chosen = movements.first { $0.accountID != nil } ?? movements.first { $0.deltaCents != nil }
            movements = chosen.map { [$0] } ?? []
            if let first = movements.first, first.deltaCents == 0 {
                movements[0] = ParsedAccountMovement(accountID: first.accountID, deltaCents: nil)
            }
            if let stray {
                if movements.isEmpty { movements = [ParsedAccountMovement(accountID: nil, deltaCents: stray)] }
                else if movements[0].deltaCents == nil {
                    movements[0] = ParsedAccountMovement(accountID: movements[0].accountID, deltaCents: stray)
                }
            }
            // Neither an account nor an amount: 未指定, as before.
            if let first = movements.first, first.accountID == nil, first.deltaCents == nil { movements = [] }
            method = movements.isEmpty ? nil : .sgdAccount
        default:
            if let value = actual {
                switch type {
                case .personalExpense where value > 0, .personalIncome where value < 0: actual = -value
                case .personalExpense where value == 0, .personalIncome where value == 0: actual = nil
                case nil:
                    // The model only leaves the direction empty when it cannot
                    // tell: record an expense and ask the user to check.
                    type = .personalExpense
                    if value > 0 { actual = -value; issues.append(CandidateIssueText.directionGuessed) }
                    else if value == 0 { actual = nil; issues.append(CandidateIssueText.directionGuessed) }
                default: break
                }
            } else if type == nil {
                type = .personalExpense
                issues.append(CandidateIssueText.directionGuessed)
            }
            if let value = category {
                let allowed = type == .personalIncome ? TransactionCategory.incomeCategories
                    : TransactionCategory.expenseCategories
                if !allowed.contains(value) { category = nil }
            }
            // A missing or wrong-direction category is 其他／其他收入 (editable).
            if category == nil { category = type == .personalIncome ? .otherIncome : .otherExpense }
            // An account the model could not name is 未指定, not a question.
            if movements.count == 1, movements[0].accountID == nil { movements = [] }
            if movements.count == 1, movements[0].deltaCents == nil, let actual {
                movements[0] = ParsedAccountMovement(accountID: movements[0].accountID, deltaCents: actual)
            }
            if method == .rmb { method = nil }
            method = movements.isEmpty ? nil : .sgdAccount
        }

        let account = movements.first?.accountID.flatMap { byID[$0] }
        let decision = CandidateCurrencyDecision.decide(
            statedCurrency: fields.stated, currencyText: fields.text, originalText: source.originalText,
            account: account, location: source.locationCode, records: records)
        if let doubt = decision.doubt, doubt != CandidateIssueText.currencyMissing { issues.append(doubt) }
        // 3.15: an outside currency needs one account charged in its own.
        let isOutside = OutsideCurrencyTable.contains(decision.currency)
        if isOutside {
            actual = actual.flatMap { rescaled($0, to: decision.currency) }
            movements = account.map { $0.type == .cash } ?? true ? [] : Array(movements.prefix(1))
            method = movements.isEmpty ? nil : .sgdAccount
        }
        // 3.2 (用户 2026-12-17): a personal record paid from (or into) an
        // account in another currency changes the account in its own currency.
        let accountCurrency = crossCurrency(type: type, account: account, movements: &movements,
                                            recordCurrency: decision.currency, fields: fields,
                                            source: source, issues: &issues)
        // 3.16: no question when the note gives what the account was charged
        // in its own currency: the other amount is the price where I was.
        if decision.doubt == CandidateIssueText.currencyMissing,
           accountCurrency == nil || movements.first?.deltaCents == nil {
            issues.append(CandidateIssueText.currencyMissing)
        }
        // Money going out of a cash account that does not hold the currency
        // cannot be recorded (3.0 PROPOSAL 3.3); a transport card or "other"
        // account takes no other currency for a 资金往来 (2026-11-23).
        if isOutside {
            if accountCurrency == nil { issues.append(CandidateIssueText.needsChargedAccount) }
        } else if accountCurrency == nil, let account, !account.currencies.contains(decision.currency) {
            let outgoing = type == .personalExpense || (movements.first?.deltaCents ?? 0) < 0
            if account.type.isSingleCurrency {
                issues.append(CandidateIssueText.singleCurrencyAccount)
            } else if outgoing, !account.type.hasPrimaryCurrency || type == .nonPersonalPayment {
                issues.append(CandidateIssueText.cashLacksCurrency)
            }
        }
        for movement in movements {
            if movement.accountID == nil { issues.append(CandidateIssueText.needsAccount) }
            // 3.2: a cross-currency change may wait after approval (待补充).
            if movement.deltaCents == nil, accountCurrency == nil { issues.append(CandidateIssueText.needsAccountAmount) }
        }
        if type == nil, !issues.contains(CandidateIssueText.recordAdjustmentManually) {
            issues.append(CandidateIssueText.needsType)
        }
        if actual == nil, type != nil { issues.append(CandidateIssueText.needsAmount) }

        return ParsedTransactionCandidate(
            id: UUID(), transactionDate: date, type: type,
            category: type == .personalExpense || type == .personalIncome ? category : nil,
            transactionDescription: title.title, actualAmountCents: actual,
            amountBasis: actual == nil ? .unknown : .sgd, paymentMethod: method, movements: movements,
            merchantOrLocation: title.merchant, notes: row["notes"] as? String,
            sourceExcerpt: excerpt, ambiguities: unique(issues),
            currency: decision.currency, secondCurrency: accountCurrency,
            statedCurrency: fields.stated, currencyText: fields.text,
            statedSecondCurrency: fields.toStated, secondCurrencyText: fields.toText)
    }

    /// 3.2 (提示词 1.3, 用户 2026-12-17): the currency of a personal record's one
    /// account change when it differs from the record's, or nil.
    /// - The model reported the account side's currency (toCurrency/Text) and
    ///   the account holds it → that currency, with the amount it copied
    ///   (e.g. 8 新币, paid 41.33 元人民币 by 微信 CNY → 微信 -41.33 CNY).
    /// - Otherwise, when the account lacks the record's currency, a bank card,
    ///   transport card or "other" account changes in its own currency; only
    ///   the foreign amount is known, so the change waits (待补充).
    /// Cash keeps the 3.0 rule (spending refused, income adds a line).
    private static func crossCurrency(type: TransactionType?, account: ParsingAccount?,
                                      movements: inout [ParsedAccountMovement], recordCurrency: String,
                                      fields: CurrencyFields, source: RawEntrySourceSnapshot,
                                      issues: inout [String]) -> String? {
        guard type == .personalExpense || type == .personalIncome, movements.count == 1,
              let account, let accountID = movements[0].accountID else { return nil }
        let sign: Int64 = type == .personalExpense ? -1 : 1
        if fields.toStated != nil || fields.toText != nil {
            let side = CandidateCurrencyDecision.decide(
                statedCurrency: fields.toStated, currencyText: fields.toText, originalText: source.originalText,
                account: nil, location: source.locationCode)
            if side.currency != recordCurrency, account.currencies.contains(side.currency) {
                if let doubt = side.doubt { issues.append(doubt) }
                let delta = movements[0].deltaCents.flatMap { $0 == 0 || $0 == .min ? nil : sign * abs($0) }
                movements[0] = ParsedAccountMovement(accountID: accountID, deltaCents: delta)
                return side.currency
            }
        }
        guard !account.currencies.contains(recordCurrency) else { return nil }
        let charge: String?
        if account.type.hasPrimaryCurrency { charge = account.primaryCurrency }
        else if account.type.isSingleCurrency { charge = account.currencies.first }
        else { charge = nil }
        guard let charge, charge != recordCurrency else { return nil }
        movements[0] = ParsedAccountMovement(accountID: accountID, deltaCents: nil)
        return charge
    }

    /// 兑换／转账 (提示词 1.0): movements[0] is the sending end, movements[1] the
    /// receiving end. Signs are set by position; a missing amount in the same
    /// currency copies the other end (like the 兑换／转账 page); across
    /// currencies it stays empty and waits after approval (待补充). Each end's
    /// currency is decided by the same rule as any candidate.
    private static func transferCandidate(_ row: [String: Any], date: Date,
                                          title: CandidateTitleNormalizer.Result, excerpt: String,
                                          issues reported: [String], movements input: [ParsedAccountMovement],
                                          source: RawEntrySourceSnapshot, byID: [UUID: ParsingAccount],
                                          fields: CurrencyFields) -> ParsedTransactionCandidate {
        var issues = reported
        var ends = input
        while ends.count < 2 { ends.append(ParsedAccountMovement(accountID: nil, deltaCents: nil)) }
        var sent = ends[0].deltaCents.map { -abs($0) }
        var received = ends[1].deltaCents.map { abs($0) }
        if sent == 0 { sent = nil }
        if received == 0 { received = nil }
        let fromAccount = ends[0].accountID.flatMap { byID[$0] }
        let toAccount = ends[1].accountID.flatMap { byID[$0] }
        let from = CandidateCurrencyDecision.decide(
            statedCurrency: fields.stated, currencyText: fields.text, originalText: source.originalText,
            account: fromAccount, location: source.locationCode)
        var toCurrency = from.currency
        if fields.toStated != nil || fields.toText != nil {
            let to = CandidateCurrencyDecision.decide(
                statedCurrency: fields.toStated, currencyText: fields.toText, originalText: source.originalText,
                account: toAccount, location: source.locationCode)
            toCurrency = to.currency
            if let doubt = to.doubt, doubt != CandidateIssueText.currencyMissing { issues.append(doubt) }
        }
        // A missing currency shows below as an account that does not hold it.
        if let doubt = from.doubt, doubt != CandidateIssueText.currencyMissing { issues.append(doubt) }
        if toCurrency == from.currency {
            if sent == nil, let received { sent = -received }
            if received == nil, let sent { received = -sent }
        }
        if let fromAccount, !fromAccount.currencies.contains(from.currency) {
            issues.append(CandidateIssueText.cashLacksCurrency)
        }
        if let toAccount, toAccount.type.isSingleCurrency, !toAccount.currencies.contains(toCurrency) {
            issues.append(CandidateIssueText.singleCurrencyAccount)
        }
        if ends[0].accountID == nil || ends[1].accountID == nil { issues.append(CandidateIssueText.needsTransferEnds) }
        if sent == nil && received == nil { issues.append(CandidateIssueText.needsTransferAmount) }
        return ParsedTransactionCandidate(
            id: UUID(), transactionDate: date, type: .internalTransfer, category: nil,
            transactionDescription: title.title, actualAmountCents: 0, amountBasis: .sgd,
            paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: ends[0].accountID, deltaCents: sent),
                        ParsedAccountMovement(accountID: ends[1].accountID, deltaCents: received)],
            merchantOrLocation: title.merchant, notes: row["notes"] as? String,
            sourceExcerpt: excerpt, ambiguities: unique(issues),
            currency: from.currency, secondCurrency: toCurrency == from.currency ? nil : toCurrency,
            statedCurrency: fields.stated, currencyText: fields.text,
            statedSecondCurrency: fields.toStated, secondCurrencyText: fields.toText)
    }

    private static func amount(_ value: Any?) throws -> Int64? {
        guard let text = value as? String else { return nil }
        guard let cents = try? Money.parseSigned(text) else { throw ParsingError.invalidCandidate }
        return cents
    }

    private static func parseDate(_ text: String) throws -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...9999).contains(parts[0]) else { throw ParsingError.invalidCandidate }
        let calendar = ParsingContract.calendar
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components) else { throw ParsingError.invalidCandidate }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        guard actual.year == parts[0], actual.month == parts[1], actual.day == parts[2] else {
            throw ParsingError.invalidCandidate
        }
        return date
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    /// Only the schema subset used above is supported. Missing nullable keys are
    /// rejected just like extra keys; ordinary Decodable synthesis would not do this.
    private static func validateSchema(_ value: Any, schema: [String: Any]) throws {
        let types = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] } ?? []
        if value is NSNull {
            guard types.contains("null") else { throw ParsingError.invalidResponse }
            return
        }
        if types.contains("object") {
            guard let object = value as? [String: Any], let properties = schema["properties"] as? [String: Any],
                  Set(object.keys) == Set(properties.keys) else { throw ParsingError.invalidResponse }
            for (key, child) in properties {
                guard let childSchema = child as? [String: Any], let item = object[key] else {
                    throw ParsingError.invalidResponse
                }
                try validateSchema(item, schema: childSchema)
            }
        } else if types.contains("array") {
            guard let array = value as? [Any], let items = schema["items"] as? [String: Any],
                  let maximum = schema["maxItems"] as? Int, array.count <= maximum else {
                throw ParsingError.invalidResponse
            }
            for item in array { try validateSchema(item, schema: items) }
        } else if types.contains("string") {
            guard let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ParsingError.invalidResponse
            }
            if let maximum = schema["maxLength"] as? Int, text.unicodeScalars.count > maximum {
                throw ParsingError.invalidResponse
            }
            if let choices = schema["enum"] as? [Any], !choices.contains(where: { ($0 as? String) == text }) {
                throw ParsingError.invalidResponse
            }
            if let pattern = schema["pattern"] as? String {
                guard let match = text.range(of: pattern, options: .regularExpression),
                      match == text.startIndex..<text.endIndex else { throw ParsingError.invalidResponse }
            }
        } else {
            throw ParsingError.invalidResponse
        }
    }
}
