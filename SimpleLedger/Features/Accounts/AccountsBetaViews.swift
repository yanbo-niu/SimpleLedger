import SwiftUI

/// 账户 in Beta 版 (screen 24): the totals on the page, then one card per
/// account in the colour of its type. Amounts come from `AccountsView`.
struct AccountsBetaSummary: View {
    let totals: [AccountsView.CurrencyTotal]?
    let nextSync: String?
    let sync: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("当前余额合计")
                Spacer()
                Text("比上次同步")
            }
            .chatFont(15).foregroundStyle(ChatStyle.note)
            if let totals {
                if totals.isEmpty {
                    Text(verbatim: "0.00").chatFont(40, .medium).foregroundStyle(ChatStyle.note)
                        .accessibilityIdentifier("accountCurrentTotal")
                }
                ForEach(Array(totals.enumerated()), id: \.element.currency) { index, total in row(total, isFirst: index == 0) }
            } else {
                Text("暂不可用").chatFont(24, .medium).foregroundStyle(ChatStyle.note)
            }
            HStack(spacing: 8) {
                if let nextSync {
                    Text("下次自动同步 \(nextSync)").chatFont(15).foregroundStyle(ChatStyle.note)
                        .accessibilityIdentifier("accountNextAutoSync")
                }
                Spacer(minLength: 8)
                Button("同步", action: sync)
                    .chatFont(17, .medium)
                    .foregroundStyle(ChatStyle.link)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("同步余额")
                    .accessibilityIdentifier("accountSyncBalances")
            }
            .padding(.top, 6)
        }
        // Clear of the list's rounded corner.
        .padding(.top, 14)
    }

    private func row(_ total: AccountsView.CurrencyTotal, isFirst: Bool) -> some View {
        // At the largest text sizes the change goes under the total, which is never cut.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            BetaTotal(currency: total.currency, number: Money.grouped(total.current, currency: total.currency),
                      size: isFirst ? 40 : 21)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Money.display(total.current, currency: total.currency))
                .accessibilityIdentifier("accountCurrentTotal-\(total.currency)")
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if let change = total.change {
                Text(verbatim: Money.unsignedGrouped(change, currency: total.currency))
                    .chatFont(15).monospacedDigit()
                    .foregroundStyle(change < 0 ? ChatStyle.danger : (change > 0 ? ChatStyle.income : ChatStyle.note))
                    .fixedSize()
                    .accessibilityLabel(total.changeText)
                    .accessibilityIdentifier("accountSyncChange-\(total.currency)")
            }
        }
    }
}

/// The rows of one account's card: name and type, then a row per currency.
struct AccountBetaHeader: View {
    let group: AccountGroupSnapshot

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: group.name).chatFont(18, .semibold).foregroundStyle(ChatStyle.text)
            Spacer(minLength: 0)
            Text(verbatim: kind).chatFont(13).foregroundStyle(group.type.betaNote).multilineTextAlignment(.trailing)
        }
        .contentShape(Rectangle())
    }

    private var kind: String {
        guard let primary = group.primaryCurrency else { return group.type.localizedName }
        return group.type.localizedName + AppText.comma + String(localized: "主币种 \(primary)")
    }
}

struct AccountBetaLine: View {
    let currency: String
    let balance: String
    let type: SGDAccountType
    let isFirst: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: currency).chatFont(14).foregroundStyle(type.betaNote)
            Spacer(minLength: 8)
            Text(verbatim: balance).chatFont(isFirst ? 24 : 19, .medium).monospacedDigit().foregroundStyle(ChatStyle.text)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
    }
}

extension SGDAccountType {
    var betaCard: Color {
        switch self {
        case .bank: ChatStyle.color(dark: 0x101D30, light: 0xE1EBF8)
        case .cash: ChatStyle.color(dark: 0x0F241B, light: 0xDDF0E6)
        case .transportCard: ChatStyle.color(dark: 0x2A1D0D, light: 0xF8EAD6)
        case .other: ChatStyle.color(dark: 0x1E1A36, light: 0xE7E4F8)
        }
    }

    /// Small words on that card.
    var betaNote: Color {
        switch self {
        case .bank: ChatStyle.color(dark: 0x9DB4D3, light: 0x3F5F87)
        case .cash: ChatStyle.color(dark: 0x93BDA3, light: 0x3A6B4C)
        case .transportCard: ChatStyle.color(dark: 0xCBA877, light: 0x7A5A24)
        case .other: ChatStyle.color(dark: 0xB0A9D8, light: 0x5A5290)
        }
    }
}
