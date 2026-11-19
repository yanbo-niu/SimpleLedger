import Foundation

/// Decimal text is converted directly to integer minor units (cents for the
/// three preset currencies); no floating-point money. 3.0: renamed from
/// SGDAmount; the number of decimals comes from CurrencyTable. Callers that
/// pass no currency get SGD, the currency of every pre-3.0 record.
enum Money {
    /// Independent account changes allow zero and either sign.
    static func parseSigned(_ text: String, currency: String = CurrencyTable.legacyCode) throws -> Int64 {
        try cents(from: text, allowsSign: true, decimals: CurrencyTable.decimals(currency),
                  invalid: ManualTransactionError.invalidMovementAmount,
                  outOfRange: ManualTransactionError.amountOutOfRange)
    }

    /// A positive amount typed without a sign (the main amount field).
    static func parse(_ text: String, currency: String = CurrencyTable.legacyCode) throws -> Int64 {
        let value = try cents(from: text, allowsSign: false, decimals: CurrencyTable.decimals(currency),
                              invalid: ManualTransactionError.invalidAmount,
                              outOfRange: ManualTransactionError.amountOutOfRange)
        guard value > 0 else { throw ManualTransactionError.invalidAmount }
        return value
    }

    /// The one decimal-text → minor-unit parser. Digits, optional "." with
    /// 1…`decimals` decimals, and (when allowed) a leading "+"/"-". Checked
    /// integer arithmetic over the full Int64 range, including Int64.min; never
    /// floating point. Callers choose the errors shown to the user.
    static func cents(from text: String, allowsSign: Bool, decimals: Int = 2,
                      invalid: Error, outOfRange: Error) throws -> Int64 {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let negative = allowsSign && input.first == "-"
        if allowsSign, input.first == "-" || input.first == "+" { input.removeFirst() }
        let parts = input.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || (decimals > 0 && (1...decimals).contains(parts[1].count)) else {
            throw invalid
        }
        var digits = String(parts[0])
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        digits += fraction + String(repeating: "0", count: decimals - fraction.count)
        let limit = negative ? Int64.min.magnitude : UInt64(Int64.max)
        var magnitude: UInt64 = 0
        for digit in digits.utf8 {
            let (scaled, multiplyOverflow) = magnitude.multipliedReportingOverflow(by: 10)
            let (next, addOverflow) = scaled.addingReportingOverflow(UInt64(digit - 48))
            guard !multiplyOverflow, !addOverflow, next <= limit else { throw outOfRange }
            magnitude = next
        }
        if negative && magnitude == Int64.min.magnitude { return Int64.min }
        return negative ? -Int64(magnitude) : Int64(magnitude)
    }

    /// formatted(_:) without a leading minus sign, for text that states the
    /// direction in words or its own sign. Safe for Int64.min.
    static func unsignedFormatted(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        let text = formatted(cents, currency: currency)
        return cents < 0 ? String(text.dropFirst()) : text
    }

    /// Plain number text ("-5.80"), used for CSV, the AI prompt and inputs.
    static func formatted(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        let decimals = CurrencyTable.decimals(currency)
        // magnitude is also safe for Int64.min.
        let magnitude = cents.magnitude
        guard decimals > 0 else { return "\(cents < 0 ? "-" : "")\(magnitude)" }
        var scale: UInt64 = 1
        for _ in 0..<decimals { scale *= 10 }
        let fraction = String(magnitude % scale)
        let padded = String(repeating: "0", count: decimals - fraction.count) + fraction
        return "\(cents < 0 ? "-" : "")\(magnitude / scale).\(padded)"
    }
}

extension Money {
    /// On-screen amount text (2.10, 3.0 design): code first, then a space and
    /// the grouped number — "SGD 1,226.00", "-JPY 5.80". CSV and the AI prompt
    /// use plain numbers, never this.
    static func display(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        (cents < 0 ? "-" : "") + currency + " " + unsignedGrouped(cents, currency: currency)
    }

    /// display(_:) with "+" for positive values: "+SGD 500.00", "SGD 0.00".
    static func displaySigned(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        (cents > 0 ? "+" : "") + display(cents, currency: currency)
    }

    /// grouped(_:) without a minus sign.
    static func unsignedGrouped(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        let text = grouped(cents, currency: currency)
        return cents < 0 ? String(text.dropFirst()) : text
    }

    /// Thousands-grouped number text ("1,226.00"), derived from the exact
    /// integer formatting; never used for parsing or arithmetic.
    static func grouped(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        let plain = formatted(cents, currency: currency)
        let negative = plain.hasPrefix("-")
        let body = negative ? String(plain.dropFirst()) : plain
        let parts = body.split(separator: ".", maxSplits: 1)
        var integer = String(parts[0])
        var groups: [String] = []
        while integer.count > 3 {
            groups.insert(String(integer.suffix(3)), at: 0)
            integer.removeLast(3)
        }
        groups.insert(integer, at: 0)
        let decimals = parts.count > 1 ? "." + parts[1] : ""
        return (negative ? "-" : "") + groups.joined(separator: ",") + decimals
    }
}
