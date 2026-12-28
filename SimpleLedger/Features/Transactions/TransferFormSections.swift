import SwiftUI

/// 3.0 design 06 form body: "从" and "到" cards, each with an account
/// capsule, a large amount and a currency capsule; then date and notes. Used
/// by the 兑换／转账 sheet and by the manual entry page's 兑换／转账 type.
struct TransferFormSections: View {
    @Binding var draft: ExchangeDraft
    let groups: [AccountGroupSnapshot]
    var focused: FocusState<Bool>.Binding
    @Environment(\.isBeta) private var isBeta

    var body: some View {
        if isBeta { betaSections } else { classicSections }
    }

    // MARK: Beta 版 (screen 25)

    @ViewBuilder
    private var betaSections: some View {
        Section {
            VStack(spacing: 12) {
                betaCard(title: String(localized: "从"), end: draft.from, isFrom: true)
                Image(systemName: "chevron.down").foregroundStyle(ChatStyle.note).accessibilityHidden(true)
                betaCard(title: String(localized: "到"), end: draft.to, isFrom: false)
                Text(verbatim: summary).chatFont(16).foregroundStyle(ChatStyle.note)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                    .accessibilityIdentifier("transferSummary")
            }
            .listRowSeparator(.hidden)
            .betaRowSpacing()
            BetaDateRow(title: String(localized: "日期"), date: $draft.date, id: "transferDate")
            LabeledContent("备注") {
                TextField("可选", text: $draft.notes)
                    .multilineTextAlignment(.trailing)
                    .focused(focused)
                    .accessibilityIdentifier("transferNotes")
            }
        }
    }

    /// "DBS 减少 SGD 48.60，现金 增加 MYR 150.00。不算支出。…"
    private var summary: String {
        func change(_ end: ExchangeEnd, isFrom: Bool) -> String? {
            guard let group = groups.first(where: { $0.id == end.groupID }),
                  let cents = try? Money.parse(end.amountText, currency: end.currency), cents > 0 else { return nil }
            return ChatMovementText.text(.init(account: group.name, cents: isFrom ? -cents : cents, currency: end.currency))
        }
        let changes = [change(draft.from, isFrom: true), change(draft.to, isFrom: false)].compactMap { $0 }
        let rule = String(localized: "不算支出。两边都自己填，有一边不知道可以先空着。")
        return changes.isEmpty ? rule : changes.joined(separator: AppText.comma) + AppText.period + rule
    }

    private func betaCard(title: String, end: ExchangeEnd, isFrom: Bool) -> some View {
        let key = isFrom ? "From" : "To"
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: title).foregroundStyle(ChatStyle.note)
                Spacer(minLength: 12)
                BetaMenuChip(title: groups.first { $0.id == end.groupID }?.name ?? String(localized: "选择账户")) {
                    ForEach(groups) { group in
                        Button(group.name) { selectAccount(group, isFrom: isFrom) }
                    }
                }
                .accessibilityIdentifier("transfer\(key)Account")
            }
            HStack(spacing: 12) {
                AmountTextField(String(localized: "先空着"), text: amountBinding(isFrom: isFrom), currency: end.currency)
                    .chatFont(40, .medium).monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .focused(focused)
                    .accessibilityLabel("\(title)的金额")
                    .accessibilityIdentifier("transfer\(key)Amount")
                BetaMenuChip(title: end.currency) {
                    ForEach(currencyChoices(isFrom: isFrom), id: \.self) { code in
                        Button("\(CurrencyTable.localizedName(code)) \(code)") {
                            isFrom ? draft.setFromCurrency(code) : draft.setToCurrency(code)
                        }
                    }
                }
                .accessibilityLabel("\(title)的币种 \(end.currency)")
                .accessibilityIdentifier("transfer\(key)Currency")
            }
        }
        .padding(20)
        .background(ChatStyle.card, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(ChatStyle.line, lineWidth: 1) }
    }

    // MARK: Classic

    @ViewBuilder
    private var classicSections: some View {
        Section {
            VStack(spacing: 6) {
                endCard(title: String(localized: "从"), end: draft.from, isFrom: true)
                Image(systemName: "arrow.down")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular, in: Circle())
                    .accessibilityHidden(true)
                endCard(title: String(localized: "到"), end: draft.to, isFrom: false)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())

        Section {
            DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                .accessibilityIdentifier("transferDate")
            LabeledContent("备注") {
                TextField("可选，比如：机场 ATM 取现", text: $draft.notes)
                    .multilineTextAlignment(.trailing)
                    .focused(focused)
                    .accessibilityIdentifier("transferNotes")
            }
        } footer: {
            Text(draft.hasAnyAmount && (draft.from.amountText.isEmpty || draft.to.amountText.isEmpty)
                 ? "不算收入，也不算支出。两边金额都手填，不换算。空着的一边保存后进「待补充」，等银行扣款出来再填。"
                 : "不算收入，也不算支出。两边金额都手填，不换算。")
        }
    }

    private func amountBinding(isFrom: Bool) -> Binding<String> {
        Binding(get: { isFrom ? draft.from.amountText : draft.to.amountText },
                set: { isFrom ? draft.setFromAmount($0) : draft.setToAmount($0) })
    }

    private func endCard(title: String, end: ExchangeEnd, isFrom: Bool) -> some View {
        let key = isFrom ? "From" : "To"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(groups) { group in
                        Button(group.name) { selectAccount(group, isFrom: isFrom) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(groups.first { $0.id == end.groupID }?.name ?? String(localized: "选择账户"))
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.fill.tertiary, in: Capsule())
                }
                .accessibilityIdentifier("transfer\(key)Account")
            }
            HStack {
                AmountTextField(String(localized: "可先留空"), text: amountBinding(isFrom: isFrom), currency: end.currency)
                    .font(.system(size: 40, weight: .bold)).monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .focused(focused)
                    .accessibilityLabel("\(title)的金额")
                    .accessibilityIdentifier("transfer\(key)Amount")
                Menu {
                    ForEach(currencyChoices(isFrom: isFrom), id: \.self) { code in
                        Button("\(CurrencyTable.localizedName(code)) \(code)") {
                            isFrom ? draft.setFromCurrency(code) : draft.setToCurrency(code)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(end.currency).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                }
                .accessibilityLabel("\(title)的币种 \(end.currency)")
                .accessibilityIdentifier("transfer\(key)Currency")
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// "从" offers the currencies the account holds; "到" offers every
    /// currency (the receiving account gains a new line when saved).
    private func currencyChoices(isFrom: Bool) -> [String] {
        let end = isFrom ? draft.from : draft.to
        guard isFrom, let group = groups.first(where: { $0.id == end.groupID }) else {
            return CurrencyTable.all.map(\.code)
        }
        return group.lines.map(\.currency)
    }

    private func selectAccount(_ group: AccountGroupSnapshot, isFrom: Bool) {
        if isFrom {
            draft.from.groupID = group.id
            if !group.lines.contains(where: { $0.currency == draft.from.currency }),
               let first = group.primaryCurrency ?? group.lines.first?.currency {
                draft.setFromCurrency(first)
            }
        } else {
            draft.to.groupID = group.id
        }
    }
}
