import SwiftData
import SwiftUI

/// 3.0 design 06: 兑换／转账 sheet (form body in `TransferFormSections`). No
/// category, income or expense wording, no rate and no fee field. Opens a
/// stored transfer for editing, or a prefilled one from 记账页“去兑换”.
struct TransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: ExchangeDraft
    @State private var saver = ExchangeSaver()
    @State private var editor = TransactionEditor()
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var errorMessage: String?
    @State private var confirmsDelete = false
    @Environment(\.isBeta) private var isBeta
    @State private var confirmsDiscard = false
    private let opened: ExchangeDraft
    @FocusState private var focused: Bool

    let transactionID: UUID?
    let onSaved: () -> Void
    /// Receives "已为 X 添加 JPY" when the save added a currency line.
    let onNotice: (String) -> Void

    init(transactionID: UUID? = nil, draft: ExchangeDraft = ExchangeDraft(),
         onSaved: @escaping () -> Void = {}, onNotice: @escaping (String) -> Void = { _ in }) {
        self.transactionID = transactionID
        _draft = State(initialValue: draft)
        opened = draft
        self.onNotice = onNotice
        self.onSaved = onSaved
    }

    private var busy: Bool { saver.isSaving || saver.isCompleted || editor.isSaving || editor.isCompleted }

    private var hasUnsavedInput: Bool {
        transactionID != nil ? draft != opened : draft.typedText != opened.typedText
    }

    var body: some View {
        NavigationStack {
            PageForm {
                TransferFormSections(draft: $draft, groups: groups, focused: $focused)

                if transactionID != nil {
                    Section {
                        Button(role: .destructive) { focused = false; confirmsDelete = true } label: {
                            Text("删除这笔兑换／转账").frame(maxWidth: .infinity)
                        }
                        .accessibilityIdentifier("transferDelete")
                    }
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("兑换 / 转账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).betaPlain().disabled(busy).accessibilityIdentifier("transferCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .betaAction()
                        .disabled(busy || !draft.hasAnyAmount)
                        .accessibilityIdentifier("transferSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focused = false }
                }
            }
            .alert("无法保存", isPresented: Binding(get: { errorMessage != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
            .centeredConfirmation("删除这笔兑换／转账？", isPresented: $confirmsDelete) {
                Button("删除", role: .destructive, action: delete)
                    .accessibilityIdentifier("transferConfirmDelete")
                // The dialog of 经典版 adds its own.
                if isBeta { Button("取消", role: .cancel) { } }
            } message: { Text("删除后两个账户的余额都会退回。") }
            .discardConfirmation(isPresented: $confirmsDiscard) { dismiss() }
            .onAppear(perform: load)
        }
        .interactiveDismissDisabled(busy || hasUnsavedInput)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    private func load() {
        groups = (try? AccountStore.groups(in: modelContext.container)) ?? []
    }

    private func cancel() {
        focused = false
        if hasUnsavedInput { confirmsDiscard = true } else { dismiss() }
    }

    private func save() {
        focused = false
        do {
            guard try saver.save(draft, id: transactionID, in: modelContext.container) != nil else { return }
            if let line = saver.addedLine { onNotice(ExchangeSaver.notice(line)) }
            onSaved()
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func delete() {
        guard let transactionID else { return }
        do {
            guard try editor.delete(id: transactionID, in: modelContext.container) else { return }
            onSaved()
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
