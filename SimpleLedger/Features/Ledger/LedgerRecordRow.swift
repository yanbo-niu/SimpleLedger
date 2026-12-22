import SwiftUI

/// The single row layout for a formal transaction, shared by the ledger list
/// and the category detail page. Presentation only.
struct LedgerRecordRow: View {
    let record: LedgerTransaction
    let accountNames: [UUID: String]
    /// Each account line's currency (3.0); missing entries are SGD.
    var accountCurrencies: [UUID: String] = [:]
    /// The category detail page already names the category, so it is omitted there.
    var showsCategory = true

    var body: some View {
        // 3.0 designs 09/10: the code first in a smaller grey, then the amount;
        // spending shows no minus sign, income a "+" in green.
        let amount = Group {
            if let actual = record.actualAmountCents {
                MoneyText(cents: actual == .min ? .max : abs(actual), currency: record.currencyCode,
                          font: .body.weight(.medium), signed: actual > 0)
            } else {
                Text(LedgerPresentation.amountText(for: record)).font(.body.weight(.medium)).monospacedDigit()
            }
        }
        .foregroundStyle(record.actualAmountCents.map { $0 > 0 ? Color.green : Color.primary } ?? .primary)

        VStack(alignment: .leading, spacing: 5) {
            // The amount always stays on the first line at the trailing edge;
            // a long title wraps (up to 3 lines) in the remaining width.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(record.transactionDescription).font(.body)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                amount
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
            let subtitle = subtitleLine
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let values = try? record.readFinancials(),
               values.actualAmountCents == 0 || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    Text("\(accountNames[movement.accountID] ?? String(localized: "账户不可用")) \(Self.compact(movement.deltaCents, currency: accountCurrencies[movement.accountID] ?? CurrencyTable.legacyCode))")
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let status = LedgerPresentation.financialStatusText(for: record) {
                Text(status).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            // Design 09: a 3pt grey bar on the row's leading edge marks 待补充.
            // It sits in the empty inset, so the name and amount never move.
            if record.isAwaitingAmount {
                UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                       bottomTrailingRadius: 1.5, topTrailingRadius: 1.5)
                    .fill(.secondary)
                    .frame(width: 3)
                    .padding(.vertical, 4)
                    .offset(x: -20)
                    .accessibilityLabel("待补充")
                    .accessibilityIdentifier("awaitingMarker")
            }
        }
    }

    /// Account changes under a row: "现金 −JPY 1,000.00" / "+SGD 50.00".
    private static func compact(_ cents: Int64, currency: String) -> String {
        let sign = cents < 0 ? "−" : (cents > 0 ? "+" : "")
        return sign + currency + " " + Money.unsignedGrouped(cents, currency: currency)
    }

    private var subtitleLine: String {
        var parts: [String] = []
        if showsCategory {
            parts.append(record.actualAmountCents == 0 || !(record.type == .personalExpense || record.type == .personalIncome)
                         ? String(localized: "资金往来") : record.category?.localizedName ?? String(localized: "未分类"))
        }
        if let merchant = record.merchantOrLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            parts.append(merchant)
        }
        if let values = try? record.readFinancials(), values.movements.count == 1,
           values.actualAmountCents != 0, values.movements[0].deltaCents == values.actualAmountCents {
            parts.append(accountNames[values.movements[0].accountID] ?? String(localized: "账户不可用"))
        } else if let payment = LedgerPresentation.paymentText(for: record),
                  (try? record.readFinancials().movements.isEmpty) != false {
            parts.append(payment)
        }
        return parts.joined(separator: " · ")
    }
}
