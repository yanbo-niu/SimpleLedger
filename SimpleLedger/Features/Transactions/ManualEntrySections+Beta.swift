import SwiftUI

/// 手动记账 in Beta 版 (screens 26, 27): the amount first, category and payment
/// laid out openly. The draft, its rules and its checks are the same.
extension ManualEntrySections {
    @ViewBuilder
    var betaSections: some View {
        Section {
            if draft.isPersonal {
                BetaTabs(items: betaKinds, selection: entryKind, isSpread: false)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .betaRowSpacing(top: 0, bottom: 0)
            } else {
                LabeledContent("用途", value: LedgerPresentation.typeName(draft.type))
                    .accessibilityIdentifier("manualPurpose")
            }
            if !isExchange {
                betaAmount
                if let chargeCard { betaCharge(chargeCard) }
                betaChange
                betaDetails
            }
        } footer: {
            if !isExchange, !draft.isPersonal { Text(financialHelp).pageNote() }
        }
        if isExchange { TransferFormSections(draft: $exchangeDraft, groups: groups, focused: isEditing) }
    }

    private var betaKinds: [BetaTabs<EntryKind>.Item] {
        let kinds: [BetaTabs<EntryKind>.Item] = [
            .init(value: .expense, title: String(localized: "支出"), label: String(localized: "个人支出"), id: "manualType-expense"),
            .init(value: .income, title: String(localized: "收入"), label: String(localized: "个人收入"), id: "manualType-income"),
            .init(value: .exchange, title: String(localized: "兑换 / 转账"), id: "manualType-exchange")]
        return transactionID == nil ? kinds : Array(kinds.prefix(2))
    }

    private var betaAmount: some View {
        HStack(spacing: 12) {
            AmountTextField("0.00", text: $draft.amountText,
                            prompt: missing.contains(.amount) ? Text("0.00").foregroundStyle(ChatStyle.danger) : nil,
                            currency: draft.currency)
                .chatFont(56, .medium)
                .monospacedDigit()
                .minimumScaleFactor(0.4)
                .focused(isEditing)
                .accessibilityLabel("金额（\(draft.currency)）")
                .accessibilityIdentifier("manualAmount")
                .disabled(!draft.isPersonal)
            BetaMenuChip(title: draft.currency) {
                ForEach(CurrencyTable.all) { currency in
                    Button("\(currency.localizedName) \(currency.code)") { draft.currency = currency.code }
                }
                if draft.isPersonal {
                    Divider()
                    Button("其他币种…") { picksOutsideCurrency = true }
                }
            }
            .sheet(isPresented: $picksOutsideCurrency) {
                OutsideCurrencyPicker { draft.currency = $0 }
            }
            .accessibilityLabel("币种 \(draft.currency)")
            .accessibilityIdentifier("manualCurrency")
        }
        .listRowSeparator(.hidden)
        .betaRowSpacing(top: 6, bottom: 10)
    }

    /// 实际扣款: empty stays 待补充 and is asked in the chat.
    private func betaCharge(_ card: (group: AccountGroupSnapshot, currency: String)) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.type == .personalIncome ? "实际到账" : "实际扣款").chatFont(17)
                Text(transactionID == nil ? "不知道就先空着，会在聊天里再问你" : "不知道就先空着，留在「待补充」里").chatFont(13).foregroundStyle(ChatStyle.note)
            }
            Spacer(minLength: 0)
            Text(verbatim: card.currency).chatFont(13).foregroundStyle(ChatStyle.note)
            AmountTextField("", text: $draft.actualChargeText,
                            prompt: Text("未补充").foregroundStyle(ChatStyle.danger), currency: card.currency)
                .multilineTextAlignment(.trailing)
                .chatFont(20, .medium).monospacedDigit()
                .frame(maxWidth: 110)
                .focused(isEditing)
                .accessibilityLabel("实际扣款（\(card.currency)）")
                .accessibilityIdentifier("manualActualCharge")
        }
    }

    /// "DBS 会减少 SGD 9.50"  单独填写
    @ViewBuilder
    private var betaChange: some View {
        if let reviewMessage = draft.financialReviewMessage {
            Text(reviewMessage).chatFont(13).foregroundStyle(ChatStyle.warning)
                .accessibilityIdentifier("manualFinancialReview")
        }
        if draft.usesCustomMovements { movementFields }
        let canCustomize = draft.isPersonal && !draft.hasOutsideCurrency && draft.accountSelection != .rmb && chargeCard == nil
        let words = betaPreview
        if words != nil || canCustomize {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: words ?? "").foregroundStyle(ChatStyle.note)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("manualActualPreview")
                if canCustomize {
                    Button(draft.usesCustomMovements ? "跟金额一样" : "单独填写") {
                        draft.setCustomMovements(!draft.usesCustomMovements)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ChatStyle.link)
                    .accessibilityIdentifier("customMovements")
                }
            }
            .chatFont(15)
        }
    }

    private var betaPreview: String? {
        let chargeCurrency = chargeCard?.currency
        do {
            var preview = draft
            preview.chargeCurrency = chargeCurrency
            guard let values = try preview.financialPreview(accountIDs: Set(accounts.map(\.id))) else {
                return String(localized: "原账户影响尚未确定，保留原记录并等待复核。")
            }
            guard !values.movements.isEmpty else {
                return values.crossCurrencyAccountID == nil ? String(localized: "没选账户，余额不会变") : nil
            }
            return values.movements.map { movement in
                let isCharge = movement.accountID == values.crossCurrencyAccountID
                let amount = AmountStyle.magnitude(movement.deltaCents, currency: isCharge ? chargeCurrency ?? draft.currency : draft.currency)
                let name = accountName(movement.accountID)
                return movement.deltaCents < 0 ? String(localized: "\(name) 会减少 \(amount)")
                    : String(localized: "\(name) 会增加 \(amount)")
            }.joined(separator: AppText.comma)
        } catch {
            // No amount error before an amount has been typed.
            let isEmpty = draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return draft.isPersonal && isEmpty ? nil : error.localizedDescription
        }
    }

    @ViewBuilder
    private var betaDetails: some View {
        betaField(String(localized: "内容"), prompt: "必填", isMissing: missing.contains(.description), text: $draft.description,
                  id: "manualDescription")
        if draft.isPersonal {
            BetaChips(title: String(localized: "分类"),
                      items: draft.categories.map { .init(value: $0, title: $0.localizedName) },
                      selected: choice?.wrappedValue.category == false ? nil : draft.category,
                      isMissing: missing.contains(.category)) { category in
                draft.category = category
                choice?.wrappedValue.category = true
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("manualCategory")
            BetaChips(title: String(localized: "支付方式"),
                      items: paymentOptions.map { .init(value: $0.selection, title: $0.title, label: $0.label) },
                      selected: choice?.wrappedValue.payment == false ? nil : draft.accountSelection,
                      isMissing: missing.contains(.payment)) { option in
                isEditing.wrappedValue = false
                draft.selectPayment(option)
                choice?.wrappedValue.payment = true
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("manualPayment")
            keptAccounts
            if chargeCard == nil { currencyNotice }
            if accountLoadFailed { Button("账户读取失败，轻点重试", action: reloadAccounts) }
        }
        BetaDateRow(title: String(localized: "日期"), date: $draft.date, id: "manualDate")
        betaField(String(localized: "商家／地点"), prompt: "可选", text: $draft.merchantOrLocation, id: "manualMerchant")
        betaField(String(localized: "备注"), prompt: "可选", text: $draft.notes, axis: .vertical, id: "manualNotes")
    }

    private func betaField(_ title: String, prompt: LocalizedStringKey, isMissing: Bool = false, text: Binding<String>,
                           axis: Axis = .horizontal, id: String) -> some View {
        LabeledContent(title) {
            TextField(title, text: text,
                      prompt: Text(prompt).foregroundStyle(isMissing ? ChatStyle.danger : ChatStyle.note), axis: axis)
                .multilineTextAlignment(.trailing)
                .lineLimit(axis == .vertical ? 1...4 : 1...1)
                .focused(isEditing)
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
    }
}
