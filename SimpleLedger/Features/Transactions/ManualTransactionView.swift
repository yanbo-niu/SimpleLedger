import SwiftData
import SwiftUI

struct ManualTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: ManualTransactionDraft
    @State private var saver = ManualTransactionSaver()
    @State private var editor = TransactionEditor()
    @State private var errorMessage: String?
    @State private var errorTitle = String(localized: "无法保存")
    @State private var showsDeleteConfirmation = false
    @State private var accounts: [AccountSnapshot] = []
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountLoadFailed = false
    @State private var exchangeItem: IdentifiedExchange?
    /// 3.0 内部修正（2026-11-27）：新记账的第三个类型「兑换／转账」，页面原地换成从／到表单。
    @State private var isExchange = false
    @State private var exchangeDraft: ExchangeDraft
    @State private var exchangeSaver = ExchangeSaver()
    @State private var notice: String?
    @State private var confirmsDiscard = false
    /// How a saved record's draft looked when it opened.
    @State private var openedState: [String]?
    @FocusState private var isEditing: Bool

    let transactionID: UUID?
    let onSaved: () -> Void
    /// Receives "已为 X 添加 JPY" when an exchange saved here added a currency line.
    let onNotice: (String) -> Void
    /// Receives the new record (not an edited one); the chat remembers it.
    let onRecorded: (UUID) -> Void

    init(
        transactionID: UUID? = nil,
        draft: ManualTransactionDraft = ManualTransactionDraft(),
        onSaved: @escaping () -> Void,
        onNotice: @escaping (String) -> Void = { _ in },
        onRecorded: @escaping (UUID) -> Void = { _ in }
    ) {
        self.transactionID = transactionID
        self._draft = State(initialValue: draft)
        self._exchangeDraft = State(initialValue: ExchangeDraft())
        self.onSaved = onSaved
        self.onNotice = onNotice
        self.onRecorded = onRecorded
    }

    private var operationFinishedOrRunning: Bool {
        saver.isSaving || saver.savedID != nil || editor.isSaving || editor.isCompleted
            || exchangeSaver.isSaving || exchangeSaver.isCompleted
    }

    private var hasUnsavedInput: Bool {
        if transactionID != nil { return openedState.map { $0 != draft.editState } ?? false }
        return !draft.typedText.isEmpty || !exchangeDraft.typedText.isEmpty
    }

    var body: some View {
        NavigationStack {
            PageForm {
                ManualEntrySections(
                    draft: $draft, isExchange: $isExchange, exchangeDraft: $exchangeDraft,
                    transactionID: transactionID, accounts: accounts, groups: groups,
                    accountNames: accountNames, accountLoadFailed: accountLoadFailed,
                    reloadAccounts: loadAccounts,
                    openExchange: { exchangeItem = IdentifiedExchange(draft: $0) },
                    isEditing: $isEditing)

                if transactionID != nil {
                    Section {
                        Button(role: .destructive) {
                            isEditing = false
                            showsDeleteConfirmation = true
                        } label: {
                            Text("删除交易").frame(maxWidth: .infinity)
                        }
                        .accessibilityIdentifier("deleteTransaction")
                    }
                }
            }
            .disabled(operationFinishedOrRunning)
            .scrollDismissesKeyboard(.interactively)
            .onAppear(perform: loadAccounts)
            .navigationTitle(transactionID != nil ? "编辑交易" : "手动记账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).betaPlain()
                        .disabled(operationFinishedOrRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(transactionID == nil ? "保存" : "保存修改", action: isExchange ? saveExchange : save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .betaAction()
                        .disabled(operationFinishedOrRunning
                                  || (isExchange ? !exchangeDraft.hasAnyAmount : draft.isBlockedByCurrency(in: groups)))
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                        .accessibilityIdentifier("keyboardDone")
                }
            }
            .sheet(item: $exchangeItem) { item in
                TransferView(draft: item.draft, onSaved: { loadAccounts() }, onNotice: { notice = $0 })
            }
            .noticeToast($notice)
            .discardConfirmation(isPresented: $confirmsDiscard) { dismiss() }
            .alert(errorTitle, isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? String(localized: "请检查输入后重试。"))
            }
            .confirmationDialog("删除这笔交易？", isPresented: $showsDeleteConfirmation, titleVisibility: .visible) {
                Button("删除交易", role: .destructive, action: delete)
                    .accessibilityIdentifier("confirmDeleteTransaction")
                Button("取消", role: .cancel) { }
                    .accessibilityIdentifier("cancelDeleteTransaction")
            } message: {
                Text("删除后无法恢复。")
            }
        }
        .interactiveDismissDisabled(operationFinishedOrRunning || hasUnsavedInput)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    private func loadAccounts() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            groups = try AccountStore.groups(in: modelContext.container)
            accountNames = try AccountStore.names(in: modelContext.container)
            accountLoadFailed = false
            draft.remapAccount(accounts: accounts, groups: groups)
            if openedState == nil { openedState = draft.editState }
        } catch {
            accountLoadFailed = true
        }
    }

    private func cancel() {
        isEditing = false
        if hasUnsavedInput { confirmsDiscard = true } else { dismiss() }
    }

    private func save() {
        isEditing = false
        draft.chargeCurrency = draft.chargeCard(in: groups)?.currency
        do {
            if let transactionID {
                guard try editor.update(id: transactionID, draft: draft, in: modelContext.container) else { return }
            } else {
                guard let id = try saver.save(draft, in: modelContext.container) else { return }
                onRecorded(id)
            }
            onSaved()
            dismiss()
        } catch {
            errorTitle = String(localized: "无法保存")
            errorMessage = error.localizedDescription
        }
    }

    private func saveExchange() {
        isEditing = false
        do {
            guard let id = try exchangeSaver.save(exchangeDraft, in: modelContext.container) else { return }
            onRecorded(id)
            if let line = exchangeSaver.addedLine { onNotice(ExchangeSaver.notice(line)) }
            onSaved()
            dismiss()
        } catch {
            errorTitle = String(localized: "无法保存")
            errorMessage = error.localizedDescription
        }
    }

    private func delete() {
        guard let transactionID else { return }
        do {
            guard try editor.delete(id: transactionID, in: modelContext.container) else { return }
            onSaved()
            dismiss()
        } catch {
            errorTitle = String(localized: "删除失败")
            errorMessage = error.localizedDescription
        }
    }
}

/// Sheet item wrapper for the "去兑换" exchange draft.
struct IdentifiedExchange: Identifiable {
    let id = UUID()
    let draft: ExchangeDraft
}
