import SwiftData
import SwiftUI

/// Pure integer arithmetic for "填实际余额": difference = actual − current.
enum BalanceAdjustmentMath {
    static func difference(actual: Int64, current: Int64) throws -> Int64 {
        let (value, overflow) = actual.subtractingReportingOverflow(current)
        guard !overflow else { throw FinancialError.overflow }
        return value
    }

    /// The same draft the former swipe flow produced, with the computed change:
    /// a balance adjustment (actual personal amount 0) on exactly this account.
    static func draft(accountID: UUID, accountName: String, differenceCents: Int64,
                      notes: String, availableAccountIDs: Set<UUID>) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.type = .balanceAdjustment
        draft.prepareForTypeChange(from: .personalExpense, availableAccountIDs: availableAccountIDs)
        draft.description = "\(accountName)余额调整"
        draft.notes = notes
        draft.movementDrafts = [ManualMovementDraft(accountID: accountID,
                                                    amountText: SGDAmount.formatted(differenceCents))]
        return draft
    }
}

/// The user enters the balance shown by their bank; the app records one
/// adjustment for the difference. Saving re-reads the balance and refuses if
/// it changed since the sheet computed the difference.
struct BalanceAdjustmentView: View {
    let account: AccountSnapshot
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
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
        return try? SGDAmount.parseSigned((isNegative ? "-" : "") + text)
    }

    private var differenceCents: Int64? {
        guard let actualCents, let currentBalance else { return nil }
        return try? BalanceAdjustmentMath.difference(actual: actualCents, current: currentBalance)
    }

    private var busy: Bool { saver.isSaving || saver.savedID != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("当前余额") {
                        Text(currentBalance.map { "S$" + SGDAmount.grouped($0) } ?? "暂不可用").monospacedDigit()
                    }
                    .accessibilityIdentifier("adjustCurrentBalance")
                    LabeledContent("实际余额（SGD）") {
                        TextField("0.00", text: $actualText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityIdentifier("adjustActualBalance")
                    }
                    Toggle("实际余额为负数", isOn: $isNegative)
                        .accessibilityIdentifier("adjustActualNegative")
                } header: {
                    Text(verbatim: account.draft.name)
                } footer: {
                    Text("输入银行 App 中显示的实际余额，简记将自动记录差额调整，不计入个人收支。")
                }

                Section {
                    if let differenceCents {
                        LabeledContent("将记录调整") {
                            Text(AmountStyle.compact(differenceCents))
                                .monospacedDigit()
                                .foregroundStyle(differenceCents == 0 ? .secondary : .primary)
                        }
                        .accessibilityIdentifier("adjustDifference")
                        if differenceCents == 0 {
                            Text("与当前余额一致，无需调整。").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if !actualText.isEmpty && actualCents == nil {
                        Text("请输入有效的 SGD 金额，最多两位小数。").font(.footnote).foregroundStyle(.orange)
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
            .disabled(busy)
            .navigationTitle("记录余额调整")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("adjustCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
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
            } message: { Text(errorMessage ?? "操作未完成，请重试。") }
            .onAppear(perform: loadBalance)
        }
        .interactiveDismissDisabled(busy)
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
                errorMessage = "当前余额刚刚发生变化，请重新核对差额后再保存。"
                return
            }
            let accountIDs = Set(try AccountStore.load(in: modelContext.container).map(\.id))
            let draft = BalanceAdjustmentMath.draft(accountID: account.id, accountName: account.draft.name,
                                                    differenceCents: difference, notes: notes,
                                                    availableAccountIDs: accountIDs)
            if try saver.save(draft, in: modelContext.container) != nil { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
