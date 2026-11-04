import SwiftData
import SwiftUI

struct LedgerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var records: [LedgerTransaction] = []
    @State private var readContext: ModelContext?
    @State private var loadFailed = false
    @State private var openError: String?
    @State private var selectedEntry: EditingEntry?
    @State private var accountNames: [UUID: String] = [:]

    var title = "账本"

    private struct EditingEntry: Identifiable {
        let id: UUID
        let draft: ManualTransactionDraft
    }

    var body: some View {
        Group {
            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取账本", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的记录。")
                } actions: {
                    Button("重试", action: loadRecords)
                }
            } else if records.isEmpty {
                ContentUnavailableView(
                    "还没有记账记录",
                    systemImage: "book.closed",
                    description: Text("添加第一笔交易后，就能在这里查看。")
                )
                .accessibilityIdentifier("ledgerEmptyState")
            } else {
                List {
                    ForEach(LedgerPresentation.groups(records)) { group in
                        Section {
                            ForEach(group.transactions, id: \.id) { record in
                                if ManualTransactionDraft.canEditFinancials(record) {
                                    Button {
                                        openRecord(id: record.id)
                                    } label: {
                                        recordSummary(record)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityIdentifier("savedTransactionRow")
                                    .accessibilityHint("查看、编辑或删除这条记录")
                                } else {
                                    recordSummary(record)
                                        .accessibilityElement(children: .combine)
                                        .accessibilityIdentifier("savedTransactionRow")
                                }
                            }
                        } header: {
                            Text(LedgerPresentation.dateTitle(group.date))
                                .textCase(nil)
                                .accessibilityIdentifier("ledgerDateHeader")
                        }
                    }
                }
                .accessibilityIdentifier("ledgerList")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    CSVExportView()
                } label: {
                    Text("导出 CSV")
                }
                .accessibilityIdentifier("ledgerCSVExport")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    FinancialSummaryView()
                } label: {
                    Text("汇总")
                }
                .accessibilityIdentifier("ledgerSummary")
            }
        }
        .onAppear(perform: loadRecords)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadRecords() }
        }
        .sheet(item: $selectedEntry, onDismiss: loadRecords) { entry in
            ManualTransactionView(transactionID: entry.id, draft: entry.draft) { }
        }
        .alert("无法打开记录", isPresented: Binding(
            get: { openError != nil },
            set: { if !$0 { openError = nil } }
        )) {
            Button("知道了", role: .cancel) { openError = nil }
        } message: {
            Text(openError ?? "请刷新后重试。")
        }
    }

    private func recordSummary(_ record: LedgerTransaction) -> some View {
        let description = Text(record.transactionDescription).font(.body)
        let amount = Text(LedgerPresentation.amountText(for: record))
            .font(.body.weight(.medium))
            .monospacedDigit()

        return VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    description.fixedSize()
                    Spacer(minLength: 0)
                    amount.fixedSize()
                }
                // Keep all cents visible when a long description, large amount
                // or larger Dynamic Type cannot fit the compact horizontal row.
                VStack(alignment: .leading, spacing: 5) {
                    description.fixedSize(horizontal: false, vertical: true)
                    amount
                        .lineLimit(1)
                        .minimumScaleFactor(0.25)
                }
            }
            Text(record.actualAmountCents == 0
                 ? "\(LedgerPresentation.typeName(record.type)) · 不计个人收支"
                 : "\(LedgerPresentation.typeName(record.type)) · \(record.category?.displayName ?? "未分类")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let payment = LedgerPresentation.paymentText(for: record) {
                Text(payment).font(.caption).foregroundStyle(.secondary)
            }
            if let values = try? record.readFinancials(),
               values.actualAmountCents == 0 || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    Text("\(accountNames[movement.accountID] ?? "账户不可用") \(LedgerPresentation.signedAmountText(movement.deltaCents))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let status = LedgerPresentation.financialStatusText(for: record) {
                Text(status).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func loadRecords() {
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            accountNames = Dictionary(uniqueKeysWithValues:
                ((try? AccountStore.load(in: modelContext.container)) ?? []).map { ($0.id, $0.draft.name) })
            readContext = context
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    private func openRecord(id: UUID) {
        do {
            let draft = try LedgerReader.loadDraft(id: id, in: modelContext.container)
            selectedEntry = EditingEntry(id: id, draft: draft)
        } catch {
            openError = (error as? TransactionEditError)?.errorDescription
                ?? "无法读取这条记录，请重试。"
            loadRecords()
        }
    }
}
