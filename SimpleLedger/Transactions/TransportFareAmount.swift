import Foundation

/// 3.10: reads the amount typed into the transport reminder. Unlike
/// `AmountInputFilter` nothing is dropped or guessed: apart from one currency
/// word or symbol of the account's own currency on either side, the text must
/// be a plain number. The value itself is still parsed by `Money`.
enum TransportFareAmount {
    static func cents(from text: String, currency: String) throws -> Int64 {
        try Money.parse(number(in: text, currency: currency), currency: currency)
    }

    private static func number(in text: String, currency: String) throws -> String {
        // Full-width digits, points, commas, letters and symbols become ASCII.
        var input = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = names(of: currency)
        if let name = names.first(where: { input.lowercased().hasPrefix($0) }) {
            input = String(input.dropFirst(name.count))
        }
        if let name = names.first(where: { input.lowercased().hasSuffix($0) }) {
            input = String(input.dropLast(name.count))
        }
        // "3,2" and "3。2" are decimals. "3,200" keeps three decimals here and
        // is refused by Money, because it could also mean three thousand.
        input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(input.map { ",。｡".contains($0) ? "." : $0 })
    }

    /// Lowercase, longest first, so "S$" never leaves a part of a longer name.
    private static func names(of currency: String) -> [String] {
        guard let entry = CurrencyTable.currency(currency) else {
            return (OutsideCurrencyTable.currency(currency)?.words ?? [currency]).map { $0.lowercased() }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        }
        return Set((entry.aiNames + [entry.name, entry.symbol, entry.code]).map { $0.lowercased() })
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    }
}
