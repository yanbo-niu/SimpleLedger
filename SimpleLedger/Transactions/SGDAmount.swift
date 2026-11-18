import Foundation

/// Decimal text is converted directly to integer cents; no floating-point money.
enum SGDAmount {
    /// Independent account changes allow zero and either sign.
    static func parseSigned(_ text: String) throws -> Int64 {
        try cents(from: text, allowsSign: true,
                  invalid: ManualTransactionError.invalidMovementAmount,
                  outOfRange: ManualTransactionError.amountOutOfRange)
    }

    /// A positive amount typed without a sign (the main amount field).
    static func parse(_ text: String) throws -> Int64 {
        let value = try cents(from: text, allowsSign: false,
                              invalid: ManualTransactionError.invalidAmount,
                              outOfRange: ManualTransactionError.amountOutOfRange)
        guard value > 0 else { throw ManualTransactionError.invalidAmount }
        return value
    }

    /// The one decimal-text → cents parser. Digits, optional "." with one or
    /// two decimals, and (when allowed) a leading "+"/"-". Checked integer
    /// arithmetic over the full Int64 range, including Int64.min; never
    /// floating point. Callers choose the errors shown to the user.
    static func cents(from text: String, allowsSign: Bool,
                      invalid: Error, outOfRange: Error) throws -> Int64 {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let negative = allowsSign && input.first == "-"
        if allowsSign, input.first == "-" || input.first == "+" { input.removeFirst() }
        let parts = input.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || (1...2).contains(parts[1].count) else {
            throw invalid
        }
        var digits = String(parts[0])
        if parts.count == 2 {
            digits += parts[1]
            if parts[1].count == 1 { digits += "0" }
        } else {
            digits += "00"
        }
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
    static func unsignedFormatted(_ cents: Int64) -> String {
        let text = formatted(cents)
        return cents < 0 ? String(text.dropFirst()) : text
    }

    static func formatted(_ cents: Int64) -> String {
        // magnitude is also safe for Int64.min.
        let magnitude = cents.magnitude
        let fraction = magnitude % 100
        return "\(cents < 0 ? "-" : "")\(magnitude / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}

extension SGDAmount {
    /// Thousands-grouped display text ("1,226.00"), derived from the exact
    /// integer formatting; never used for parsing or arithmetic.
    /// On-screen amount text (2.10; same as the 3.0 design): "SGD 1,226.00",
    /// "-SGD 5.80". CSV and the AI prompt use plain numbers, never this.
    static func display(_ cents: Int64) -> String {
        (cents < 0 ? "-" : "") + "SGD " + unsignedGrouped(cents)
    }

    /// display(_:) with "+" for positive values: "+SGD 500.00", "SGD 0.00".
    static func displaySigned(_ cents: Int64) -> String {
        (cents > 0 ? "+" : "") + display(cents)
    }

    /// grouped(_:) without a minus sign.
    static func unsignedGrouped(_ cents: Int64) -> String {
        let text = grouped(cents)
        return cents < 0 ? String(text.dropFirst()) : text
    }

    static func grouped(_ cents: Int64) -> String {
        let plain = formatted(cents)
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
