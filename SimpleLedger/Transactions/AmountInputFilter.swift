import Foundation

/// 3.0: cleans what is typed or pasted into an amount field: digits and one
/// decimal point, at most `decimals` decimals (never more than three). A comma
/// used as the decimal separator (some region settings show "," on the
/// decimal pad) becomes "."; thousands separators in pasted text are dropped.
/// Signed fields keep one leading "+"/"-". Only text changes here; parsing
/// stays with `Money.cents`.
enum AmountInputFilter {
    static func sanitize(_ text: String, decimals: Int = 2, allowsSign: Bool = false,
                         locale: Locale = .current) -> String {
        let maxDecimals = min(max(decimals, 0), 3)
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var sign = ""
        if allowsSign, let first = input.first, first == "-" || first == "+" || first == "−" {
            sign = first == "+" ? "+" : "-"
            input.removeFirst()
        }
        // Full-width forms and the Chinese full stop count as the same keys.
        input = String(input.map { character -> Character in
            switch character {
            case "．", "。": "."
            case "，": ","
            default:
                if let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
                   (0xFF10...0xFF19).contains(scalar.value),
                   let digit = UnicodeScalar(scalar.value - 0xFF10 + 48) {
                    Character(digit)
                } else {
                    character
                }
            }
        })
        input = normalizeCommas(input, locale: locale)

        var result = ""
        var seenPoint = false
        var fractionCount = 0
        for character in input {
            if character.isASCII, character.isNumber {
                if seenPoint {
                    guard fractionCount < maxDecimals else { continue }
                    fractionCount += 1
                }
                result.append(character)
            } else if character == ".", !seenPoint, maxDecimals > 0 {
                seenPoint = true
                result.append(character)
            }
        }
        if result.isEmpty { return sign.isEmpty || text.isEmpty ? "" : sign }
        return sign + result
    }

    /// "1.234,56" reads the last comma as the decimal point. Otherwise a "," is
    /// the decimal point when there is no "." and it is the only
    /// comma, unless the region uses "." for decimals and exactly three digits
    /// follow it (a pasted "1,234"). Every other comma is a thousands separator.
    private static func normalizeCommas(_ input: String, locale: Locale) -> String {
        let commas = input.filter { $0 == "," }.count
        guard commas > 0 else { return input }
        if let point = input.lastIndex(of: "."), let comma = input.lastIndex(of: ","), comma > point, commas == 1 {
            // "1.234,56": the points group thousands, the comma is the decimal point.
            return input.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        if input.contains(".") || commas > 1 { return input.replacingOccurrences(of: ",", with: "") }
        let after = input.split(separator: ",", omittingEmptySubsequences: false).last ?? ""
        let regionUsesComma = (locale.decimalSeparator ?? ".") == ","
        if !regionUsesComma, after.count == 3, after.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return input.replacingOccurrences(of: ",", with: "")
        }
        return input.replacingOccurrences(of: ",", with: ".")
    }
}
