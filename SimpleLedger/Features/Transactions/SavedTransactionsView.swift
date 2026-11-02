import SwiftData
import SwiftUI

/// Basic access to saved records; ledger grouping and filtering come later.
struct SavedTransactionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var records: [LedgerTransaction] = []
    @State private var readContext: ModelContext?
    @State private var loadFailed = false
    @State private var selectedEntry: EditingEntry?

    // A value snapshot keeps the editor independent of a record being deleted
    // or replaced when the list reloads its read context.
    private struct EditingEntry: Identifiable {
        let id: UUID
        let draft: ManualTransactionDraft
    }

    var body: some View {
        NavigationStack {
            List {
                if loadFailed {
                    Text("无法读取已保存记录，请关闭后重试。")
                        .foregroundStyle(.secondary)
                } else if records.isEmpty {
                    Text("还没有已保存的交易。")
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(records) { record in
                            if record.type == .personalExpense || record.type == .personalIncome {
                                Button {
                                    selectedEntry = EditingEntry(
                                        id: record.id,
                                        draft: ManualTransactionDraft(transaction: record)
                                    )
                                } label: {
                                    recordSummary(record)
                                }
                                .buttonStyle(.plain)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("savedTransactionRow")
                                .accessibilityHint("编辑或删除这条记录")
                            } else {
                                recordSummary(record)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityIdentifier("savedTransactionRow")
                            }
                        }
                    } footer: {
                        Text("点击个人收支记录可编辑或删除。")
                    }
                }
            }
            .navigationTitle("已保存记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear(perform: loadRecords)
            .sheet(item: $selectedEntry, onDismiss: loadRecords) { entry in
                ManualTransactionView(transactionID: entry.id, draft: entry.draft) { }
            }
        }
    }

    private func recordSummary(_ record: LedgerTransaction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.transactionDescription)
                .font(.headline)
            Text("\(typeName(record.type)) · SGD \(SGDAmount.formatted(record.amountCents))")
                .monospacedDigit()
            Text("\(dateText(record.transactionDate)) · \(record.category?.displayName ?? "未分类")")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func loadRecords() {
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        let descriptor = FetchDescriptor<LedgerTransaction>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        do {
            records = try context.fetch(descriptor)
            readContext = context
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "yyyy年M月d日"
        return formatter.string(from: date)
    }

    private func typeName(_ type: TransactionType) -> String {
        switch type {
        case .personalExpense: "个人支出"
        case .personalIncome: "个人收入"
        case .nonPersonalPayment: "非本人付款"
        case .internalTransfer: "内部转账"
        case .balanceAdjustment: "余额调整"
        }
    }
}
