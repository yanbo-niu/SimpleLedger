import Foundation

/// Decimal text is converted directly to integer cents; no floating-point money.
enum SGDAmount {
    static func parse(_ text: String) throws -> Int64 {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = input.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || (1...2).contains(parts[1].count) else {
            throw ManualTransactionError.invalidAmount
        }

        // Parse the cents digits with checked arithmetic, including the upper
        // Int64 boundary. Leading zeros do not change the accepted range.
        var digits = String(parts[0])
        if parts.count == 2 {
            digits += parts[1]
            if parts[1].count == 1 { digits += "0" }
        } else {
            digits += "00"
        }
        var cents: Int64 = 0
        for digit in digits.utf8 {
            let (scaled, multiplyOverflow) = cents.multipliedReportingOverflow(by: 10)
            let (next, addOverflow) = scaled.addingReportingOverflow(Int64(digit - 48))
            guard !multiplyOverflow, !addOverflow else {
                throw ManualTransactionError.amountOutOfRange
            }
            cents = next
        }
        guard cents > 0 else { throw ManualTransactionError.invalidAmount }
        return cents
    }

    static func formatted(_ cents: Int64) -> String {
        // magnitude is also safe for Int64.min.
        let magnitude = cents.magnitude
        let fraction = magnitude % 100
        return "\(cents < 0 ? "-" : "")\(magnitude / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}
