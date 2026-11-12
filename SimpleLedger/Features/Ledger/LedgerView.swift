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
    @State private var selection = LedgerBatchSelection()
    @State private var deletionSession: LedgerBatchDeletionSession?
    @State private var pendingDeletion: LedgerBatchDeletionConfirmation?
    @State private var showsDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var deletionMessage: String?

    var title = "账本"

    private struct EditingEntry: Identifiable {
        let id: UUID
        let draft: ManualTransactionDraft
    }

    var body: some View {
        VStack(spacing: 0) {
            if selection.isSelecting {
                SelectAllBar(
                    selectedIDs: $selection.selectedIDs,
                    selectableIDs: eligibleIDs,
                    unit: "笔",
                    totalSuffix: "可选",
                    isDisabled: loadFailed || pendingDeletion != nil,
                    countIdentifier: "ledgerSelectionCount"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.vertical, 8)
                Text("仅可选择已批准交易。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.bottom, 8)
            }
            if let deletionMessage {
                Text(deletionMessage)
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.vertical, 8)
                    .accessibilityIdentifier("ledgerDeletionResult")
            }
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
                List(selection: Binding(
                    get: { selection.selectedIDs },
                    set: { if selection.isSelecting { selection.selectedIDs = $0 } }
                )) {
                    ForEach(LedgerPresentation.groups(records)) { group in
                        Section {
                            ForEach(group.transactions, id: \.id) { record in
                                if selection.isSelecting {
                                    recordSummary(record)
                                        .accessibilityElement(children: .combine)
                                        .accessibilityIdentifier("savedTransactionRow")
                                        .tag(record.id)
                                        .selectionDisabled(!LedgerBatchDeletionSession.isEligible(record))
                                } else if ManualTransactionDraft.canEditFinancials(record) {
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
                .environment(\.editMode, .constant(selection.isSelecting ? .active : .inactive))
                .accessibilityIdentifier("ledgerList")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("取消", action: cancelSelection)
                        .accessibilityIdentifier("ledgerCancelSelection")
                } else {
                    Button("选择") {
                        deletionMessage = nil
                        selection.begin()
                    }
                    .disabled(loadFailed || eligibleIDs.isEmpty)
                    .accessibilityIdentifier("ledgerSelect")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !selection.isSelecting {
                    NavigationLink {
                        CSVExportView()
                    } label: {
                        Text("导出 CSV")
                    }
                    .accessibilityIdentifier("ledgerCSVExport")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !selection.isSelecting {
                    NavigationLink {
                        FinancialSummaryView()
                    } label: {
                        Text("汇总")
                    }
                    .accessibilityIdentifier("ledgerSummary")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                if selection.isSelecting {
                    Button("删除", role: .destructive, action: prepareDeletion)
                        .disabled(selection.selectedIDs.isEmpty || loadFailed || pendingDeletion != nil)
                        .accessibilityIdentifier("ledgerDeleteSelected")
                }
            }
        }
        .onAppear(perform: loadRecords)
        .onDisappear(perform: cancelSelection)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadRecords() }
            else { cancelSelection() }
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
        .alert("删除所选交易？", isPresented: $showsDeleteConfirmation, presenting: pendingDeletion) { request in
            Button("保留全部", role: .cancel, action: cancelConfirmation)
            Button("确认删除 \(request.count) 笔", role: .destructive) {
                confirmDeletion(request)
            }
            .accessibilityIdentifier("ledgerConfirmDeletion")
        } message: { request in
            Text("将永久删除选中的 \(request.count) 笔交易，此操作无法撤销。\n原文、待确认候选和处理结果均保留，账户余额与收支汇总将重新计算。")
        }
        .alert("无法删除交易", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("知道了", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "请重新选择并确认。")
        }
    }

    private var eligibleIDs: Set<UUID> {
        Set(records.filter { LedgerBatchDeletionSession.isEligible($0) }.map(\.id))
    }

    private func cancelConfirmation() {
        deletionSession?.cancel()
        deletionSession = nil
        pendingDeletion = nil
        showsDeleteConfirmation = false
    }

    private func cancelSelection() {
        cancelConfirmation()
        selection.cancel()
    }

    private func prepareDeletion() {
        guard selection.isSelecting, !selection.selectedIDs.isEmpty, !loadFailed else { return }
        cancelConfirmation()
        do {
            let session = try LedgerBatchDeletionSession(records: records, selectedIDs: selection.selectedIDs)
            let request = try session.prepareDeletion(in: modelContext.container)
            deletionSession = session
            pendingDeletion = request
            showsDeleteConfirmation = true
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? "无法读取所选交易，请重新选择。"
            loadRecords()
        }
    }

    private func confirmDeletion(_ request: LedgerBatchDeletionConfirmation) {
        guard let session = deletionSession, pendingDeletion?.id == request.id else { return }
        // Remove the UI authorization before the synchronous destructive call.
        deletionSession = nil
        pendingDeletion = nil
        showsDeleteConfirmation = false
        do {
            let count = try session.delete(confirmationID: request.id, in: modelContext.container)
            selection.cancel()
            deletionMessage = "已删除 \(count) 笔交易。原文、候选及其他交易均保留。"
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? "未能确认删除结果，请重新读取账本核对。"
        }
        loadRecords()
    }

    private func recordSummary(_ record: LedgerTransaction) -> some View {
        let description = Text(record.transactionDescription).font(.body)
        let amount = Text(LedgerPresentation.amountText(for: record))
            .font(.body.weight(.medium))
            .monospacedDigit()

        return VStack(alignment: .leading, spacing: 5) {
            // The amount always stays on the first line at the trailing edge;
            // a long title wraps (up to 3 lines) in the remaining width.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                description
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                amount
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
            Text(categoryLine(record))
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

    private func categoryLine(_ record: LedgerTransaction) -> String {
        var parts = [LedgerPresentation.typeName(record.type),
                     record.actualAmountCents == 0 ? "不计个人收支" : record.category?.displayName ?? "未分类"]
        if let merchant = record.merchantOrLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            parts.append(merchant)
        }
        return parts.joined(separator: " · ")
    }

    private func loadRecords() {
        cancelConfirmation()
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            accountNames = Dictionary(uniqueKeysWithValues:
                ((try? AccountStore.load(in: modelContext.container)) ?? []).map { ($0.id, $0.draft.name) })
            readContext = context
            loadFailed = false
            selection.reconcile(eligibleIDs: eligibleIDs)
        } catch {
            selection.cancel()
            loadFailed = true
        }
    }

    private func openRecord(id: UUID) {
        guard !selection.isSelecting else { return }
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
