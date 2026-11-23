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
        if var object = json as? [String: Any], let value = object.removeValue(forKey: "summary") {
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
                currencyFields.append(try Self.currencyFields(&row, required: requiresCurrency))
                stripped.append(row)
            }
            object["candidates"] = stripped
            json = object
        }
        try validateSchema(json, schema: ParsingContract.schema)
        guard let root = json as? [String: Any], let rows = root["candidates"] as? [[String: Any]],
              let ambiguities = root["ambiguities"] as? [String] else { throw ParsingError.invalidResponse }
        // All candidates must validate; never return a partially decoded group.
        let candidates = try rows.enumerated().map { index, row in
            try candidate(row, source: source, accounts: accounts,
                          currencyFields: index < currencyFields.count ? currencyFields[index] : nil)
        }
        return ParsedCandidateGroup(id: UUID(), source: source, candidates: candidates, ambiguities: ambiguities,
                                    summary: summary)
    }

    struct CurrencyFields {
        let stated: String?
        let text: String?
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
        return CurrencyFields(stated: stated as? String, text: text as? String)
    }

    private static func candidate(_ row: [String: Any], source: RawEntrySourceSnapshot,
                                  accounts: [ParsingAccount],
                                  currencyFields: CurrencyFields?) throws -> ParsedTransactionCandidate {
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
        let date = try (row["transactionDate"] as? String).map { try parseDate($0) }
        if let currencyFields {
            return try currencyCandidate(row, date: date, description: description, excerpt: excerpt,
                                         issues: issues, movementRows: movementRows, source: source,
                                         accounts: accounts, fields: currencyFields)
        }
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
            if movements.count != 2 { issues.append("内部转账需要补齐两个 SGD 账户的变化。") }
            let deltas = movements.compactMap(\.deltaCents)
            if movements.count == 2 && deltas.count == 2 {
                let balanced = deltas.contains(where: { $0 < 0 }) && deltas.contains(where: { $0 > 0 })
                    && (try? FinancialEngine.checkedSum(deltas)) == 0
                if !balanced {
                    movements[1] = ParsedAccountMovement(accountID: movements[1].accountID, deltaCents: nil)
                    issues.append("转账两边金额需要一正一负且相等，请核对。")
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
                    issues.append("请补充余额调整的 SGD 账户及明确变化金额。")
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
        if let value = actual, value != 0, category == nil { issues.append("请确认个人收支分类。") }

        // Payment channel must agree with the movements and the direction.
        if method == nil && movements.contains(where: { $0.accountID != nil }) { method = .sgdAccount }
        if method == .rmb {
            let notExpense = (type != nil && type != .personalExpense) || (actual.map { $0 >= 0 } ?? false)
            if !movements.isEmpty || notExpense {
                method = movements.contains(where: { $0.accountID != nil }) ? .sgdAccount : nil
                issues.append("支付方式与收支方向或账户变化不一致，请核对。")
            } else if basis == .sgd || basis == .unknown {
                // Whether the number is already SGD is unclear: keep it, but ask.
                if actual != nil, basis == .sgd { issues.append(CandidateIssueText.checkAmount) }
                basis = actual == nil ? .missingSGDEquivalent : .explicitSGDEquivalent
            }
        }
        if method == .sgdAccount && movements.isEmpty { issues.append("请确认 SGD 账户及其变化建议。") }
        for movement in movements {
            if movement.accountID == nil { issues.append("请确认账户变化对应的真实 SGD 账户。") }
            if movement.deltaCents == nil { issues.append("请补充 SGD 账户变化金额。") }
        }

        if date == nil { issues.append("请明确交易日期。") }
        if type == nil { issues.append("请明确个人收支或资金往来的性质。") }
        if actual == nil { issues.append("请补充明确的实际个人收支 SGD 金额。") }
        if basis == .missingSGDEquivalent || basis == .unknown {
            issues.append(basis == .missingSGDEquivalent ? "请提供明确的 SGD 等值，不能自动换汇。" : "请确认金额、币种及收支性质。")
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

    /// 3.0: a candidate with a currency. Personal expense or income only;
    /// exchanges, transfers and paying for others are recorded by hand.
    /// Accounts are account groups; the line is picked at approval.
    private static func currencyCandidate(_ row: [String: Any], date: Date?, description: String, excerpt: String,
                                          issues reported: [String], movementRows: [[String: Any]],
                                          source: RawEntrySourceSnapshot, accounts: [ParsingAccount],
                                          fields: CurrencyFields) throws -> ParsedTransactionCandidate {
        var issues = reported
        var type = (row["type"] as? String).flatMap(TransactionType.init(rawValue:))
        var category = (row["category"] as? String).flatMap(TransactionCategory.init(rawValue:))
        let categoryOmitted = category == nil
        var method = (row["paymentMethod"] as? String).flatMap(PaymentMethod.init(rawValue:))
        var actual = try amount(row["actualAmount"])
        if actual == Int64.min {
            actual = nil
            issues.append(CandidateIssueText.checkAmount)
        }
        let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<UUID> = []
        var movements = movementRows.prefix(2).map { movement -> ParsedAccountMovement in
            var id: UUID?
            if let text = movement["accountID"] as? String, let value = UUID(uuidString: text),
               byID[value] != nil, seen.insert(value).inserted { id = value }
            let delta = try? amount(movement["deltaAmount"])
            return ParsedAccountMovement(accountID: id, deltaCents: delta ?? nil)
        }

        switch type {
        case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
            type = nil
            actual = nil
            category = nil
            movements = []
            method = nil
            issues.append(CandidateIssueText.recordTransferManually)
        default:
            if let value = actual {
                switch type {
                case .personalExpense where value > 0, .personalIncome where value < 0: actual = -value
                case .personalExpense where value == 0, .personalIncome where value == 0:
                    type = nil
                    issues.append(CandidateIssueText.checkNature)
                case nil:
                    type = value < 0 ? .personalExpense : (value > 0 ? .personalIncome : nil)
                default: break
                }
            }
        }
        if let value = category {
            let allowed: [TransactionCategory]? = switch type {
            case .personalIncome: TransactionCategory.incomeCategories
            case .personalExpense: TransactionCategory.expenseCategories
            default: nil
            }
            if allowed.map({ !$0.contains(value) }) ?? true { category = nil }
        }
        if categoryOmitted, let value = actual {
            if type == .personalExpense, value < 0 { category = .otherExpense }
            if type == .personalIncome, value > 0 { category = .otherIncome }
        }
        if let value = actual, value != 0, category == nil, type != nil { issues.append("请确认个人收支分类。") }

        // pre-3.0 人民币支付 does not exist for new candidates.
        if method == .rmb { method = nil }
        if method == nil && movements.contains(where: { $0.accountID != nil }) { method = .sgdAccount }
        if method == nil && !movements.isEmpty { method = .sgdAccount }

        let account = movements.first?.accountID.flatMap { byID[$0] }
        let decision = CandidateCurrencyDecision.decide(
            statedCurrency: fields.stated, currencyText: fields.text, originalText: source.originalText,
            account: account, location: source.locationCode)
        if let doubt = decision.doubt { issues.append(doubt) }
        // Money going out of a cash account that does not hold the currency
        // cannot be recorded (3.0 PROPOSAL 3.3); a transport card or "other"
        // account takes no other currency in either direction (2026-11-23).
        if let account, !account.currencies.contains(decision.currency) {
            if account.type.isSingleCurrency {
                issues.append(CandidateIssueText.singleCurrencyAccount)
            } else if type == .personalExpense, !account.type.hasPrimaryCurrency {
                issues.append(CandidateIssueText.cashLacksCurrency)
            }
        }

        if method == .sgdAccount && movements.isEmpty { issues.append(CandidateIssueText.needsAccountChoice) }
        for movement in movements {
            if movement.accountID == nil { issues.append(CandidateIssueText.needsAccount) }
            if movement.deltaCents == nil { issues.append(CandidateIssueText.needsAccountAmount) }
        }
        if date == nil { issues.append("请明确交易日期。") }
        if type == nil, !issues.contains(CandidateIssueText.recordTransferManually) {
            issues.append(CandidateIssueText.needsType)
        }
        if actual == nil, type != nil { issues.append(CandidateIssueText.needsAmount) }

        let title = CandidateTitleNormalizer.normalize(
            title: description, merchant: row["merchantOrLocation"] as? String, category: category)
        return ParsedTransactionCandidate(
            id: UUID(), transactionDate: date, type: type, category: category,
            transactionDescription: title.title, actualAmountCents: actual,
            amountBasis: actual == nil ? .unknown : .sgd, paymentMethod: method, movements: movements,
            merchantOrLocation: title.merchant, notes: row["notes"] as? String,
            sourceExcerpt: excerpt, ambiguities: unique(issues),
            currency: decision.currency, statedCurrency: fields.stated, currencyText: fields.text)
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
