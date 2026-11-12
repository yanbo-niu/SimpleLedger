import Foundation

/// Validates the same small schema sent to OpenAI, then checks local financial
/// invariants. No persistence, approval, balance calculation or text heuristics.
enum ParsingCandidateValidator {
    static func decode(_ data: Data, source: RawEntrySourceSnapshot,
                       accounts: [ParsingAccount]) throws -> ParsedCandidateGroup {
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
        try validateSchema(json, schema: ParsingContract.schema)
        guard let root = json as? [String: Any], let rows = root["candidates"] as? [[String: Any]],
              let ambiguities = root["ambiguities"] as? [String] else { throw ParsingError.invalidResponse }
        // All candidates must validate; never return a partially decoded group.
        let candidates = try rows.map { try candidate($0, source: source, accountIDs: Set(accounts.map(\.id))) }
        return ParsedCandidateGroup(id: UUID(), source: source, candidates: candidates, ambiguities: ambiguities,
                                    summary: summary)
    }

    private static func candidate(_ row: [String: Any], source: RawEntrySourceSnapshot,
                                  accountIDs: Set<UUID>) throws -> ParsedTransactionCandidate {
        guard let description = row["description"] as? String,
              var excerpt = row["sourceExcerpt"] as? String,
              let basisText = row["amountBasis"] as? String, let basis = CandidateAmountBasis(rawValue: basisText),
              var issues = row["ambiguities"] as? [String],
              let movementRows = row["movements"] as? [[String: Any]] else { throw ParsingError.invalidCandidate }
        // Models other than OpenAI often paraphrase. A non-verbatim excerpt no
        // longer rejects the group: the full original (capped like a manually
        // added candidate) is kept as evidence and the user is asked to check.
        if !source.originalText.contains(excerpt) {
            excerpt = String(source.originalText.unicodeScalars.prefix(4000))
            issues.append("原文依据未能逐字对应，请对照原文核对。")
        }
        let date = try (row["transactionDate"] as? String).map { try parseDate($0) }
        let type = (row["type"] as? String).flatMap(TransactionType.init(rawValue:))
        let category = (row["category"] as? String).flatMap(TransactionCategory.init(rawValue:))
        let method = (row["paymentMethod"] as? String).flatMap(PaymentMethod.init(rawValue:))
        let actual = try amount(row["actualAmount"])
        if date == nil { issues.append("请明确交易日期。") }
        if type == nil { issues.append("请明确个人收支或资金往来的性质。") }
        if actual == nil { issues.append("请补充明确的实际个人收支 SGD 金额。") }
        if basis == .missingSGDEquivalent || basis == .unknown {
            guard actual == nil else { throw ParsingError.invalidCandidate }
            issues.append(basis == .missingSGDEquivalent ? "请提供明确的 SGD 等值，不能自动换汇。" : "请确认金额、币种及收支性质。")
        }

        var seen: Set<UUID> = []
        let movements = try movementRows.map { movement -> ParsedAccountMovement in
            let id: UUID?
            if let text = movement["accountID"] as? String {
                guard let value = UUID(uuidString: text), accountIDs.contains(value),
                      seen.insert(value).inserted else { throw ParsingError.invalidCandidate }
                id = value
            } else {
                id = nil
                issues.append("请确认账户变化对应的真实 SGD 账户。")
            }
            let delta = try amount(movement["deltaAmount"])
            if delta == nil { issues.append("请补充 SGD 账户变化金额。") }
            return ParsedAccountMovement(accountID: id, deltaCents: delta)
        }

        if let actual {
            // Int64.min cannot be represented as a positive personal expense.
            guard actual != Int64.min else { throw ParsingError.invalidCandidate }
            switch type {
            case .personalExpense:
                guard actual < 0 else { throw ParsingError.invalidCandidate }
            case .personalIncome:
                guard actual > 0 else { throw ParsingError.invalidCandidate }
            case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
                guard actual == 0 else { throw ParsingError.invalidCandidate }
            case nil: break
            }
            if actual == 0 {
                guard category == nil else { throw ParsingError.invalidCandidate }
            } else if let category {
                let allowed = actual < 0 ? TransactionCategory.expenseCategories : TransactionCategory.incomeCategories
                guard allowed.contains(category) else { throw ParsingError.invalidCandidate }
            } else {
                issues.append("请确认个人收支分类。")
            }
        }
        if let category {
            switch type {
            case .personalExpense:
                guard TransactionCategory.expenseCategories.contains(category) else { throw ParsingError.invalidCandidate }
            case .personalIncome:
                guard TransactionCategory.incomeCategories.contains(category) else { throw ParsingError.invalidCandidate }
            case .nonPersonalPayment, .internalTransfer, .balanceAdjustment:
                throw ParsingError.invalidCandidate
            case nil: break
            }
        }

        switch method {
        case .rmb:
            guard movements.isEmpty, type == nil || type == .personalExpense,
                  basis == .explicitSGDEquivalent || basis == .missingSGDEquivalent else {
                throw ParsingError.invalidCandidate
            }
            if let actual { guard actual < 0 else { throw ParsingError.invalidCandidate } }
        case .sgdAccount:
            if movements.isEmpty { issues.append("请确认 SGD 账户及其变化建议。") }
        case nil:
            // An unspecified channel may retain an unresolved movement, but
            // cannot silently assign a known account under the unspecified label.
            guard movements.allSatisfy({ $0.accountID == nil }) else { throw ParsingError.invalidCandidate }
        }

        switch type {
        case .internalTransfer:
            guard method != .rmb else { throw ParsingError.invalidCandidate }
            if movements.count != 2 { issues.append("内部转账需要补齐两个 SGD 账户的变化。") }
            let deltas = movements.compactMap(\.deltaCents)
            if movements.count == 2 && deltas.count == 2 {
                guard deltas.contains(where: { $0 < 0 }), deltas.contains(where: { $0 > 0 }),
                      let sum = try? FinancialEngine.checkedSum(deltas), sum == 0 else {
                    throw ParsingError.invalidCandidate
                }
            }
        case .nonPersonalPayment, .balanceAdjustment:
            guard movements.count <= 1 else { throw ParsingError.invalidCandidate }
            // A source omitted from a non-personal event is still optional.
            // An explicit balance adjustment necessarily needs its target.
            if movements.isEmpty && type == .balanceAdjustment {
                issues.append("请补充余额调整的 SGD 账户及明确变化金额。")
            }
            if let delta = movements.first?.deltaCents {
                guard delta != 0 else { throw ParsingError.invalidCandidate }
            }
        case .personalExpense, .personalIncome, nil: break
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

    private static func amount(_ value: Any?) throws -> Int64? {
        guard let text = value as? String else { return nil }
        guard let cents = try? SGDAmount.parseSigned(text) else { throw ParsingError.invalidCandidate }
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
