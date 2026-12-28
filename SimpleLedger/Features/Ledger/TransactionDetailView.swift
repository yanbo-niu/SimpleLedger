import SwiftData
import SwiftUI

struct TransactionDetailView: View {
    let transactionID: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var detail: TransactionDetailSnapshot?
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountCurrencies: [UUID: String] = [:]
    @State private var transferEditing: TransferDraftItem?
    @State private var loadFailed = false
    @State private var editing: EditingDraft?
    @State private var confirmsDelete = false
    @State private var editor = TransactionEditor()
    @State private var errorMessage: String?
    @State private var notice: String?
    @Environment(\.isBeta) private var isBeta

    private struct EditingDraft: Identifiable {
        let id = UUID()
        let draft: ManualTransactionDraft
    }

    private struct TransferDraftItem: Identifiable {
        let id = UUID()
        let draft: ExchangeDraft
    }

    var body: some View {
        PageList {
            if isBeta, let detail {
                TransactionDetailBetaSections(detail: detail, accountNames: accountNames, accountCurrencies: accountCurrencies) {
                    confirmsDelete = true
                }
            } else if let detail {
                header(detail)
                moneySection(detail)
                Section("详情") {
                    LabeledContent("支付方式", value: detail.paymentText)
                    LabeledContent("商家／地点", value: nonEmpty(detail.merchant) ?? String(localized: "未填写"))
                    LabeledContent("备注", value: nonEmpty(detail.notes) ?? String(localized: "未填写"))
                }
                Section("来源") {
                    VStack(alignment: .leading, spacing: 6) {
                        if let source = detail.sourceText {
                            Text(verbatim: "「\(source)」")
                                .lineLimit(4)
                                .textSelection(.enabled)
                        }
                        Text(detail.originText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("transactionDetailSource")
                }
                if detail.canEdit {
                    Section {
                        Button(role: .destructive) { confirmsDelete = true } label: {
                            Text("删除这笔交易").frame(maxWidth: .infinity)
                        }
                        .accessibilityIdentifier("transactionDetailDelete")
                    } footer: {
                        Text("删除后余额和汇总会重新计算，原文不会被删除。")
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                    }
                }
            } else if loadFailed {
                ContentUnavailableView("无法读取这笔交易", systemImage: "exclamationmark.triangle",
                                       description: Text("请返回账本刷新后重试。"))
            }
        }
        .listSectionSpacing(20)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail?.canEdit == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑", action: openEditor)
                        .tint(isBeta ? ChatStyle.link : .primary)
                        .accessibilityIdentifier("transactionDetailEdit")
                }
            }
        }
        .sheet(item: $editing, onDismiss: load) { item in
            ManualTransactionView(transactionID: transactionID, draft: item.draft) { }
        }
        .sheet(item: $transferEditing, onDismiss: load) { item in
            TransferView(transactionID: transactionID, draft: item.draft, onNotice: { notice = $0 })
        }
        .noticeToast($notice)
        .confirmationDialog("删除这笔交易？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除交易", role: .destructive, action: delete)
                .accessibilityIdentifier("transactionDetailConfirmDelete")
            Button("取消", role: .cancel) { }
        } message: {
            Text("删除后无法恢复。原文、候选和处理结果都会保留。")
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? String(localized: "操作未完成，请重试。")) }
        .onAppear(perform: load)
        .accessibilityIdentifier("transactionDetail")
    }

    @ViewBuilder
    private func header(_ detail: TransactionDetailSnapshot) -> some View {
        Section {
            VStack(spacing: 6) {
                Text(kindText(detail))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: detail.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("transactionDetailTitle")
                Text(detail.financials.map { Money.displaySigned($0.actualAmountCents, currency: detail.currency) } ?? String(localized: "待核对"))
                    .font(.system(size: 52, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(AmountStyle.color(detail.financials?.actualAmountCents))
                    .accessibilityIdentifier("transactionDetailAmount")
                Text(TransactionDetailReader.format(detail.date, "yyyy年M月d日 EEEE"))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let status = detail.statusText {
                    Text(status).font(.footnote).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func moneySection(_ detail: TransactionDetailSnapshot) -> some View {
        if let values = detail.financials {
            Section {
                LabeledContent("实际个人收支") {
                    Text(Money.displaySigned(values.actualAmountCents, currency: detail.currency)).monospacedDigit()
                }
                .accessibilityIdentifier("transactionDetailActual")
                ForEach(Array(values.movements.enumerated()), id: \.offset) { index, movement in
                    LabeledContent(accountNames[movement.accountID] ?? String(localized: "账户不可用")) {
                        Text(Money.displaySigned(movement.deltaCents, currency: currency(of: movement)))
                            .monospacedDigit()
                    }
                    .accessibilityIdentifier("transactionDetailMovement\(index)")
                }
                if values.isAwaitingAmount, let cross = values.crossCurrencyAccountID {
                    LabeledContent(accountNames[cross] ?? String(localized: "账户不可用")) {
                        Text("未补充").foregroundStyle(.red)
                    }
                    .accessibilityIdentifier("transactionDetailAwaiting")
                }
            } header: {
                Text("资金变动")
            } footer: {
                if let text = movementExplanation(values) { Text(text) }
            }
        }
    }

    private func kindText(_ detail: TransactionDetailSnapshot) -> String {
        switch detail.type {
        case .personalExpense, .personalIncome:
            return detail.category?.localizedName ?? LedgerPresentation.typeName(detail.type)
        default:
            return String(localized: "资金往来 · \(LedgerPresentation.typeName(detail.type))")
        }
    }

    private func movementExplanation(_ values: TransactionFinancials) -> String? {
        if values.movements.isEmpty {
            return values.actualAmountCents == 0 ? nil : String(localized: "未关联账户，不影响账户余额。")
        }
        let changes = values.movements.map { movement -> String in
            let name = accountNames[movement.accountID] ?? String(localized: "账户")
            let magnitude = AmountStyle.magnitude(movement.deltaCents, currency: currency(of: movement))
            return movement.deltaCents < 0
                ? String(localized: "\(name) 余额减少 \(magnitude)")
                : String(localized: "\(name) 余额增加 \(magnitude)")
        }.joined(separator: AppText.comma)
        if values.actualAmountCents == 0 {
            return String(localized: "不计入个人收支，但\(changes)。")
        }
        return changes + AppText.period
    }

    private func currency(of movement: AccountMovement) -> String {
        accountCurrencies[movement.accountID] ?? CurrencyTable.legacyCode
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func load() {
        do {
            detail = try TransactionDetailReader.load(id: transactionID, in: modelContext.container)
            accountNames = (try? AccountStore.names(in: modelContext.container)) ?? [:]
            accountCurrencies = (try? AccountStore.currencies(in: modelContext.container)) ?? [:]
            loadFailed = false
            // Deleted from the edit form: return to the ledger.
            if detail == nil { dismiss() }
        } catch {
            detail = nil
            loadFailed = true
        }
    }

    private func openEditor() {
        do {
            if detail?.type == .internalTransfer {
                // 3.0: transfers open in the 兑换／转账 sheet.
                if let draft = try TransactionDetailReader.exchangeDraft(id: transactionID, in: modelContext.container) {
                    transferEditing = TransferDraftItem(draft: draft)
                    return
                }
            }
            editing = EditingDraft(draft: try LedgerReader.loadDraft(id: transactionID, in: modelContext.container))
        } catch {
            errorMessage = (error as? TransactionEditError)?.errorDescription ?? String(localized: "无法读取这条记录，请重试。")
        }
    }

    private func delete() {
        do {
            if try editor.delete(id: transactionID, in: modelContext.container) { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
