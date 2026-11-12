import SwiftData
import SwiftUI

/// Read-only snapshot of one formal transaction for the detail page.
struct TransactionDetailSnapshot {
    let id: UUID
    let date: Date
    let type: TransactionType
    let category: TransactionCategory?
    let title: String
    let merchant: String?
    let notes: String?
    let financials: TransactionFinancials?
    let paymentText: String
    let statusText: String?
    let sourceText: String?
    let originText: String
    let canEdit: Bool
}

enum TransactionDetailReader {
    /// Fresh, read-only fetch; never mutates or repairs storage.
    static func load(id: UUID, in container: ModelContainer) throws -> TransactionDetailSnapshot? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = false
        guard let transaction = try context.fetch(descriptor).first else { return nil }
        let approved = FinancialLedgerReader.isApproved(transaction)
        let financials = approved ? try? transaction.readFinancials() : nil

        var groups = FetchDescriptor<PendingCandidateGroup>()
        groups.includePendingChanges = false
        let approval = try context.fetch(groups).first {
            $0.hasValidCompletionReceipt && ($0.postedTransactionIDs ?? []).contains(id)
        }
        let origin: String
        if let approvedAt = approval?.approvedAt {
            origin = "AI 转录 · 你在 \(Self.format(approvedAt, "M月d日 HH:mm")) 批准"
        } else {
            origin = "手动记账 · 记入于 \(Self.format(transaction.createdAt, "M月d日 HH:mm"))"
        }
        let source = transaction.rawEntrySource?.originalText
            ?? (approval == nil ? nil : transaction.originalInput)
        return TransactionDetailSnapshot(
            id: transaction.id, date: transaction.transactionDate, type: transaction.type,
            category: transaction.category, title: transaction.transactionDescription,
            merchant: transaction.merchantOrLocation, notes: transaction.notes,
            financials: financials,
            paymentText: LedgerPresentation.paymentText(for: transaction) ?? "未指定",
            statusText: LedgerPresentation.financialStatusText(for: transaction),
            sourceText: source.flatMap { $0.isEmpty ? nil : $0 },
            originText: origin,
            canEdit: ManualTransactionDraft.canEditFinancials(transaction))
    }

    static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

struct TransactionDetailView: View {
    let transactionID: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var detail: TransactionDetailSnapshot?
    @State private var accountNames: [UUID: String] = [:]
    @State private var loadFailed = false
    @State private var editing: EditingDraft?
    @State private var confirmsDelete = false
    @State private var editor = TransactionEditor()
    @State private var errorMessage: String?

    private struct EditingDraft: Identifiable {
        let id = UUID()
        let draft: ManualTransactionDraft
    }

    var body: some View {
        List {
            if let detail {
                header(detail)
                moneySection(detail)
                Section("详情") {
                    LabeledContent("支付方式", value: detail.paymentText)
                    LabeledContent("商家/地点", value: nonEmpty(detail.merchant) ?? "未填写")
                    LabeledContent("备注", value: nonEmpty(detail.notes) ?? "未填写")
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
                        .tint(.primary)
                        .accessibilityIdentifier("transactionDetailEdit")
                }
            }
        }
        .sheet(item: $editing, onDismiss: load) { item in
            ManualTransactionView(transactionID: transactionID, draft: item.draft) { }
        }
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
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "请重试。") }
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
                Text(detail.financials.map { LedgerPresentation.signedAmountText($0.actualAmountCents) } ?? "待复核")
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
                    Text(LedgerPresentation.signedAmountText(values.actualAmountCents)).monospacedDigit()
                }
                .accessibilityIdentifier("transactionDetailActual")
                ForEach(Array(values.movements.enumerated()), id: \.offset) { index, movement in
                    LabeledContent(accountNames[movement.accountID] ?? "账户不可用") {
                        Text(AmountStyle.compact(movement.deltaCents)).monospacedDigit()
                    }
                    .accessibilityIdentifier("transactionDetailMovement\(index)")
                }
            } header: {
                Text("钱怎么动的")
            } footer: {
                if let text = movementExplanation(values) { Text(text) }
            }
        }
    }

    private func kindText(_ detail: TransactionDetailSnapshot) -> String {
        switch detail.type {
        case .personalExpense, .personalIncome:
            return detail.category?.displayName ?? LedgerPresentation.typeName(detail.type)
        default:
            return "资金往来 · " + LedgerPresentation.typeName(detail.type)
        }
    }

    private func movementExplanation(_ values: TransactionFinancials) -> String? {
        if values.movements.isEmpty {
            return values.actualAmountCents == 0 ? nil : "没有记入任何 SGD 账户，不影响账户余额。"
        }
        let changes = values.movements.map { movement -> String in
            let name = accountNames[movement.accountID] ?? "账户"
            let magnitude = AmountStyle.magnitude(movement.deltaCents)
            return "\(name) 余额\(movement.deltaCents < 0 ? "减少" : "增加")了 \(magnitude)"
        }.joined(separator: "，")
        if values.actualAmountCents == 0 {
            return "不计入个人收支，但\(changes)。"
        }
        return changes + "。"
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func load() {
        do {
            detail = try TransactionDetailReader.load(id: transactionID, in: modelContext.container)
            accountNames = Dictionary(((try? AccountStore.load(in: modelContext.container)) ?? [])
                .map { ($0.id, $0.draft.name) }, uniquingKeysWith: { first, _ in first })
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
            editing = EditingDraft(draft: try LedgerReader.loadDraft(id: transactionID, in: modelContext.container))
        } catch {
            errorMessage = (error as? TransactionEditError)?.errorDescription ?? "无法读取这条记录，请重试。"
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
