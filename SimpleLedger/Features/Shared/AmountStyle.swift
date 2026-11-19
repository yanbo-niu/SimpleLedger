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
    static func compact(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        let formatted = Money.unsignedFormatted(cents, currency: currency)
        if cents < 0 { return "−" + formatted }
        return cents > 0 ? "+" + formatted : formatted
    }

    /// "SGD 412.60" magnitude text for totals that are always shown unsigned.
    static func magnitude(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        currency + " " + Money.unsignedGrouped(cents, currency: currency)
    }
}

/// 3.0 design: the currency code in a smaller secondary style before the
/// number in the normal style ("SGD 1,226.00"). Never wraps or shrinks; the
/// accessibility label reads the full text.
struct MoneyText: View {
    let cents: Int64
    let currency: String
    var font: Font = .body
    var codeFont: Font = .footnote
    var signed = false

    var body: some View {
        let number = Money.unsignedGrouped(cents, currency: currency)
        let sign = cents < 0 ? "-" : (signed && cents > 0 ? "+" : "")
        let code = Text(verbatim: currency + " ").font(codeFont).foregroundStyle(.secondary)
        Text("\(Text(verbatim: sign))\(code)\(Text(verbatim: number))")
            .font(font)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(signed ? Money.displaySigned(cents, currency: currency)
                                       : Money.display(cents, currency: currency))
    }
}
