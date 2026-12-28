import SwiftData
import SwiftUI

/// The user enters the balance shown by their bank; the app records one
/// adjustment for the difference. Saving re-reads the balance and refuses if
/// it changed since the sheet computed the difference.
struct BalanceAdjustmentView: View {
    let account: AccountSnapshot
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isBeta) private var isBeta
    @State private var actualText = ""
    @State private var isNegative = false
    @State private var notes = ""
    @State private var currentBalance: Int64?
    @State private var hasExcludedRecords = false
    @State private var saver = ManualTransactionSaver()
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    private var actualCents: Int64? {
        let text = actualText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return try? Money.parseSigned((isNegative ? "-" : "") + text, currency: account.currency)
    }

    private var differenceCents: Int64? {
        guard let actualCents, let currentBalance else { return nil }
        return try? BalanceAdjustmentMath.difference(actual: actualCents, current: currentBalance)
    }

    private var busy: Bool { saver.isSaving || saver.savedID != nil }

    var body: some View {
        NavigationStack {
            PageForm {
                if isBeta { betaSections } else {
                Section {
                    LabeledContent("当前余额") {
                        Text(currentBalance.map { Money.display($0, currency: account.currency) } ?? String(localized: "暂不可用")).monospacedDigit()
                    }
                    .accessibilityIdentifier("adjustCurrentBalance")
                    LabeledContent("实际余额（\(account.currency)）") {
                        AmountTextField("0.00", text: $actualText, currency: account.currency)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityIdentifier("adjustActualBalance")
                    }
                    Toggle("实际余额为负数", isOn: $isNegative)
                        .accessibilityIdentifier("adjustActualNegative")
                } header: {
                    Text(verbatim: account.name)
                } footer: {
                    Text("输入银行 App 中显示的实际余额，简记将自动记录差额调整，不计入个人收支。")
                }

                Section {
                    if let differenceCents {
                        LabeledContent("将记录调整") {
                            Text(AmountStyle.compact(differenceCents, currency: account.currency))
                                .monospacedDigit()
                                .foregroundStyle(differenceCents == 0 ? .secondary : .primary)
                        }
                        .accessibilityIdentifier("adjustDifference")
                        if differenceCents == 0 {
                            Text("与当前余额一致，无需调整。").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if !actualText.isEmpty && actualCents == nil {
                        Text("请输入有效的金额，最多两位小数。").font(.footnote).foregroundStyle(.orange)
                    }
                    if hasExcludedRecords {
                        Text("账本中有待核对的交易未计入当前余额，请处理后再调整。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    LabeledContent("备注") {
                        TextField("可选", text: $notes)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityIdentifier("adjustNotes")
                    }
                }
                }
            }
            .disabled(busy)
            .navigationTitle(isBeta ? "调整余额" : "记录余额调整")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .betaPlain()
                        .accessibilityIdentifier("adjustCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .betaAction()
                        .disabled(busy || differenceCents == nil || differenceCents == 0)
                        .accessibilityIdentifier("adjustSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focused = false }
                }
            }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? String(localized: "操作未完成，请重试。")) }
            .onAppear(perform: loadBalance)
        }
        .interactiveDismissDisabled(busy)
    }

    /// Screen 62: the balance the bank shows is the large number.
    @ViewBuilder
    private var betaSections: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(account.name) 现在实际有多少？").chatFont(17).foregroundStyle(ChatStyle.note)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    AmountTextField("0.00", text: $actualText, currency: account.currency)
                        .chatFont(48, .medium).monospacedDigit()
                        .minimumScaleFactor(0.4)
                        .focused($focused)
                        .accessibilityIdentifier("adjustActualBalance")
                    Text(verbatim: account.currency).chatFont(16).foregroundStyle(ChatStyle.note)
                }
            }
            .listRowSeparator(.hidden)
        }
        Section {
            LabeledContent("简记里的余额") {
                Text(currentBalance.map { Money.display($0, currency: account.currency) } ?? String(localized: "暂不可用"))
                    .monospacedDigit()
            }
            .accessibilityIdentifier("adjustCurrentBalance")
            LabeledContent("会记一笔调整") {
                Text(verbatim: adjustmentText).monospacedDigit()
            }
            .accessibilityIdentifier("adjustDifference")
            Toggle("实际余额是负数", isOn: $isNegative)
                .accessibilityIdentifier("adjustActualNegative")
            LabeledContent("备注") {
                TextField("可选", text: $notes)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .accessibilityIdentifier("adjustNotes")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if !actualText.isEmpty && actualCents == nil {
                    Text("请输入有效的金额，最多两位小数。").chatFont(15).foregroundStyle(ChatStyle.warning)
                }
                if hasExcludedRecords {
                    Text("账本中有待核对的交易未计入当前余额，请处理后再调整。").chatFont(15).foregroundStyle(ChatStyle.warning)
                }
                Text("照银行 App 里的数字填就行。调整不算你的支出。").pageNote()
            }
        }
    }

    private var adjustmentText: String {
        guard let differenceCents else { return "—" }
        if differenceCents == 0 { return String(localized: "余额一致，不用调整") }
        let amount = AmountStyle.magnitude(differenceCents, currency: account.currency)
        return differenceCents < 0 ? String(localized: "减少 \(amount)") : String(localized: "增加 \(amount)")
    }

    private func loadBalance() {
        if let calculation = try? FinancialLedgerReader.load(in: modelContext.container) {
            currentBalance = calculation.balances[account.id]
            hasExcludedRecords = !calculation.excludedTransactionIDs.isEmpty
        } else {
            currentBalance = nil
        }
    }

    private func save() {
        focused = false
        guard let shown = currentBalance, let difference = differenceCents, difference != 0 else { return }
        do {
            // Re-read just before writing: never apply a difference computed
            // against a balance that has since changed.
            let fresh = try FinancialLedgerReader.load(in: modelContext.container).balances[account.id]
            guard fresh == shown else {
                loadBalance()
                errorMessage = String(localized: "当前余额刚刚发生变化，请重新核对差额后再保存。")
                return
            }
            let accountIDs = Set(try AccountStore.load(in: modelContext.container).map(\.id))
            let draft = BalanceAdjustmentMath.draft(accountID: account.id, accountName: account.name,
                                                    differenceCents: difference, notes: notes,
                                                    availableAccountIDs: accountIDs, currency: account.currency)
            if try saver.save(draft, in: modelContext.container) != nil { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
