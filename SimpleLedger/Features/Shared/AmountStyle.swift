import SwiftUI

/// Colour for a signed actual amount: income green, zero secondary, expense primary.
enum AmountStyle {
    static func color(_ cents: Int64?) -> Color {
        guard let cents else { return .secondary }
        if cents > 0 { return .green }
        if cents == 0 { return .secondary }
        return .primary
    }

    /// "−4.50" / "+500.00" / "0.00" without the currency prefix, for list rows.
    static func compact(_ cents: Int64) -> String {
        let formatted = SGDAmount.unsignedFormatted(cents)
        if cents < 0 { return "−" + formatted }
        return cents > 0 ? "+" + formatted : formatted
    }

    /// "S$412.60" magnitude text for totals that are always shown unsigned.
    static func magnitude(_ cents: Int64) -> String {
        let formatted = SGDAmount.grouped(cents)
        return "S$" + (cents < 0 ? String(formatted.dropFirst()) : formatted)
    }
}
