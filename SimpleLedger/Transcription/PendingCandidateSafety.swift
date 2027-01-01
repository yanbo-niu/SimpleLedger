import Foundation

/// Reuses the parser's exact schema and financial safety validation before storing
/// a group. The typed parser boundary is still checked, including injected APIs.
enum PendingCandidateSafety {
    static func validate(_ group: ParsedCandidateGroup, source: RawEntrySourceSnapshot,
                         accounts: [ParsingAccount]) throws -> ParsedCandidateGroup {
        guard group.source == source, group.formatVersion == 1,
              Set(group.candidates.map(\.id)).count == group.candidates.count,
              group.candidates.allSatisfy({ candidate in
                  // The parser adds local review reasons after the API's
                  // 16-item schema validation. Preserve all those reasons.
                  candidate.ambiguities.count <= 40 && candidate.ambiguities.allSatisfy {
                      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          && $0.unicodeScalars.count <= 512
                  } && (candidate.transactionDate?.timeIntervalSinceReferenceDate.isFinite ?? true)
              }) else {
            throw ParsingError.invalidCandidate
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = ParsingContract.calendar
        formatter.timeZone = ParsingContract.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let rows = group.candidates.map { candidate -> [String: Any] in
            var row = baseRow(candidate, formatter: formatter)
            // 3.0: re-run the same currency decision from what the model said.
            if candidate.currency != nil {
                row["currency"] = candidate.statedCurrency ?? NSNull() as Any
                row["currencyText"] = candidate.currencyText ?? NSNull() as Any
                row["toCurrency"] = candidate.statedSecondCurrency ?? NSNull() as Any
                row["toCurrencyText"] = candidate.secondCurrencyText ?? NSNull() as Any
            }
            return row
        }
        let data = try JSONSerialization.data(withJSONObject: ["candidates": rows, "ambiguities": group.ambiguities])
        let verified = try ParsingCandidateValidator.decode(data, source: source, accounts: accounts)
        return try merge(group, verified: verified, source: source)
    }

    /// At most two decimals, as the schema has them (three only for a few
    /// outside currencies, which never come from an AI with a third digit).
    private static func plain(_ cents: Int64, _ currency: String?) -> String {
        let text = Money.formatted(cents, currency: currency ?? CurrencyTable.legacyCode)
        return CurrencyTable.decimals(currency ?? CurrencyTable.legacyCode) == 3 && text.hasSuffix("0") ? String(text.dropLast()) : text
    }

    private static func baseRow(_ candidate: ParsedTransactionCandidate, formatter: DateFormatter) -> [String: Any] {
            ["transactionDate": candidate.transactionDate.map { formatter.string(from: $0) } ?? NSNull() as Any,
             "type": candidate.type?.rawValue ?? NSNull() as Any,
             "category": candidate.category?.rawValue ?? NSNull() as Any,
             "description": candidate.transactionDescription,
             "actualAmount": candidate.actualAmountCents.map { plain($0, candidate.currency) } ?? NSNull() as Any,
             "amountBasis": candidate.amountBasis.rawValue,
             "paymentMethod": candidate.paymentMethod?.rawValue ?? NSNull() as Any,
             "movements": candidate.movements.map { movement -> [String: Any] in
                 ["accountID": movement.accountID?.uuidString ?? NSNull() as Any,
                  "deltaAmount": movement.deltaCents.map { Money.formatted($0) } ?? NSNull() as Any]
             },
             "merchantOrLocation": candidate.merchantOrLocation ?? NSNull() as Any,
             "notes": candidate.notes ?? NSNull() as Any,
             "sourceExcerpt": candidate.sourceExcerpt,
             // Recheck structural safety without treating already enriched
             // local reasons as a second API response. Merge them below.
             "ambiguities": [String]()]
    }

    private static func merge(_ group: ParsedCandidateGroup, verified: ParsedCandidateGroup,
                              source: RawEntrySourceSnapshot) throws -> ParsedCandidateGroup {
        let candidates = zip(group.candidates, verified.candidates).map { original, checked in
            ParsedTransactionCandidate(
                id: original.id, transactionDate: checked.transactionDate, type: checked.type, category: checked.category,
                transactionDescription: checked.transactionDescription, actualAmountCents: checked.actualAmountCents,
                amountBasis: checked.amountBasis, paymentMethod: checked.paymentMethod, movements: checked.movements,
                merchantOrLocation: checked.merchantOrLocation, notes: checked.notes,
                sourceExcerpt: checked.sourceExcerpt,
                ambiguities: unique(original.ambiguities + checked.ambiguities),
                currency: checked.currency, secondCurrency: checked.secondCurrency)
        }
        let summary = group.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedCandidateGroup(id: group.id, source: source, candidates: candidates, ambiguities: verified.ambiguities,
                                    summary: summary.flatMap {
                                        $0.isEmpty || $0.unicodeScalars.count > ParsingContract.maximumSummaryLength ? nil : $0
                                    })
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}
