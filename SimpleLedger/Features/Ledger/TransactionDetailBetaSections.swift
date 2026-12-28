import SwiftUI

/// 交易详情 in Beta 版 (screen 22): the same facts and buttons as the classic
/// page, as sections of its list.
struct TransactionDetailBetaSections: View {
    let detail: TransactionDetailSnapshot
    let accountNames: [UUID: String]
    let accountCurrencies: [UUID: String]
    let delete: () -> Void

    var body: some View {
        header
        if let values = detail.financials { moneySection(values) }
        Section("详情") {
            if detail.type == .personalExpense || detail.type == .personalIncome {
                LabeledContent("分类", value: detail.category?.localizedName ?? String(localized: "未分类"))
            } else {
                LabeledContent("类型", value: LedgerPresentation.typeName(detail.type))
            }
            LabeledContent("支付方式", value: detail.paymentText)
            optional(String(localized: "商家／地点"), detail.merchant)
            optional(String(localized: "备注"), detail.notes)
        }
        source
        if detail.canEdit {
            Section {
                Button(role: .destructive, action: delete) {
                    Text("删除这笔交易").foregroundStyle(ChatStyle.danger)
                }
                .accessibilityIdentifier("transactionDetailDelete")
            } footer: {
                Text("删除后余额和汇总会重新计算，原文不会被删除。").pageNote()
            }
        }
    }

    private var header: some View {
        let actual = detail.financials?.actualAmountCents
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: detail.title).chatFont(24, .semibold)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("transactionDetailTitle")
                if let actual {
                    BetaTotal(currency: detail.currency,
                              number: (actual > 0 ? "+" : "") + Money.unsignedGrouped(actual, currency: detail.currency),
                              size: 52, color: actual > 0 ? ChatStyle.income : ChatStyle.text)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Money.displaySigned(actual, currency: detail.currency))
                        .accessibilityIdentifier("transactionDetailAmount")
                } else {
                    Text("待核对").chatFont(32, .medium).accessibilityIdentifier("transactionDetailAmount")
                }
                Text(TransactionDetailReader.format(detail.date, "yyyy年M月d日 EEEE"))
                    .chatFont(16).foregroundStyle(ChatStyle.note)
                if let status = detail.statusText {
                    Text(status).chatFont(13).foregroundStyle(ChatStyle.warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowSeparator(.hidden)
            .betaRowSpacing(top: 0, bottom: 8)
        }
    }

    private func moneySection(_ values: TransactionFinancials) -> some View {
        Section {
            LabeledContent(values.actualAmountCents > 0 ? "实际个人收入" : "实际个人支出") {
                Text(verbatim: AmountStyle.magnitude(values.actualAmountCents, currency: detail.currency)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("transactionDetailActual")
            ForEach(Array(values.movements.enumerated()), id: \.offset) { index, movement in
                let amount = AmountStyle.magnitude(movement.deltaCents,
                                                   currency: accountCurrencies[movement.accountID] ?? CurrencyTable.legacyCode)
                LabeledContent("\(name(movement.accountID)) 余额") {
                    Text(movement.deltaCents < 0 ? "减少 \(amount)" : "增加 \(amount)").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("transactionDetailMovement\(index)")
            }
            if values.isAwaitingAmount, let cross = values.crossCurrencyAccountID {
                LabeledContent("\(name(cross)) 余额") { Text("未补充").foregroundStyle(ChatStyle.danger) }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("transactionDetailAwaiting")
            }
        } header: {
            Text("资金变动")
        } footer: {
            if values.movements.isEmpty, values.actualAmountCents != 0, !values.isAwaitingAmount {
                Text("未关联账户，不影响账户余额。").pageNote()
            } else if values.actualAmountCents == 0 {
                Text("不计入个人收支。")
            }
        }
    }

    private var source: some View {
        Section {
            VStack(alignment: .trailing, spacing: 8) {
                if let source = detail.sourceText {
                    Text(verbatim: source).chatFont(17).foregroundStyle(ChatStyle.sentText)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .overlay { ChatStyle.bubbleShape.stroke(ChatStyle.line, lineWidth: 1) }
                        .padding(.leading, 60)
                }
                Text(detail.originText).chatFont(13).foregroundStyle(ChatStyle.note).multilineTextAlignment(.trailing)
            }
            .frame(maxWidth: .infinity, alignment: detail.sourceText == nil ? .leading : .trailing)
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("transactionDetailSource")
        } header: {
            if detail.sourceText == nil { Text("来源") } else { Text("来自这句话") }
        }
    }

    private func optional(_ title: String, _ value: String?) -> some View {
        let text = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return LabeledContent(title) {
            if text.isEmpty { Text("未填写").foregroundStyle(ChatStyle.note) } else { Text(verbatim: text) }
        }
    }

    private func name(_ id: UUID) -> String { accountNames[id] ?? String(localized: "账户不可用") }
}
