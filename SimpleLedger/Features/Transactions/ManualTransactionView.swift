import SwiftData
import SwiftUI

struct ManualTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: ManualTransactionDraft
    @State private var saver = ManualTransactionSaver()
    @State private var editor = TransactionEditor()
    @State private var errorMessage: String?
    @State private var errorTitle = "无法保存"
    @State private var showsDeleteConfirmation = false
    @State private var accounts: [AccountSnapshot] = []
    @State private var accountLoadFailed = false
    @FocusState private var isEditing: Bool

    let transactionID: UUID?
    let onSaved: () -> Void

    init(
        transactionID: UUID? = nil,
        draft: ManualTransactionDraft = ManualTransactionDraft(),
        onSaved: @escaping () -> Void
    ) {
        self.transactionID = transactionID
        self._draft = State(initialValue: draft)
        self.onSaved = onSaved
    }

    private var operationFinishedOrRunning: Bool {
        saver.isSaving || saver.savedID != nil || editor.isSaving || editor.isCompleted
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                        .accessibilityIdentifier("manualDate")

                    Picker("类型", selection: $draft.type) {
                        Text("个人支出").tag(TransactionType.personalExpense)
                        Text("个人收入").tag(TransactionType.personalIncome)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("manualType")
                    .disabled(draft.preservesIndependentMovements)

                    LabeledContent("金额（SGD）") {
                        TextField("例如 5.80", text: $draft.amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($isEditing)
                            .accessibilityLabel("金额（SGD）")
                            .accessibilityIdentifier("manualAmount")
                            .disabled(draft.preservesIndependentMovements)
                    }

                    Picker("分类", selection: $draft.category) {
                        ForEach(draft.categories, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    .accessibilityIdentifier("manualCategory")

                    TextField("描述（必填）", text: $draft.description)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualDescription")
                }

                Section {
                    Picker("支付方式", selection: $draft.accountSelection) {
                        if draft.originalSourceAccountID != nil || draft.originalDestinationAccountID != nil
                            || draft.originalFinancials?.movements.isEmpty == false
                            || draft.preservesIndependentMovements {
                            Text("保留现有账户").tag(ManualAccountSelection.keepExisting)
                        }
                        Text("未指定账户").tag(ManualAccountSelection.unspecified)
                        Text("人民币支付").tag(ManualAccountSelection.rmb)
                        ForEach(accounts) { account in
                            Text("\(account.draft.name) · \(account.draft.type.displayName)")
                                .tag(ManualAccountSelection.account(account.id))
                        }
                    }
                    .accessibilityIdentifier("manualAccount")
                    .disabled(draft.preservesIndependentMovements)
                    if draft.accountSelection == .keepExisting {
                        if let id = draft.originalSourceAccountID {
                            Text("原来源账户：\(accountName(id))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let id = draft.originalDestinationAccountID {
                            Text("原目标账户：\(accountName(id))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if accountLoadFailed {
                        Button("账户读取失败，重试", action: loadAccounts)
                    }
                    if let reviewMessage = draft.financialReviewMessage {
                        Text(reviewMessage)
                            .font(.footnote).foregroundStyle(.orange)
                            .accessibilityIdentifier("manualFinancialReview")
                    }
                    if draft.preservesIndependentMovements {
                        Text("此记录的实际收支与账户变化分别保留。目前可修改日期、分类和说明。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("账户变化") {
                        financialPreview
                    }
                    .accessibilityIdentifier("manualMovements")
                } footer: {
                    Text("金额均为 SGD。选定账户时默认同额增减；未指定账户或人民币支付不影响 SGD 账户余额。人民币支付请填写对应的 SGD 消费金额。")
                }

                Section("可选信息") {
                    TextField("商户或地点", text: $draft.merchantOrLocation)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualMerchant")
                    TextField("备注", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...4)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualNotes")
                }

                Section {
                    Text(transactionID == nil
                         ? "交易以新加坡元保存到本机。"
                         : "修改将保存到本机。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if transactionID != nil {
                    Section {
                        Button("删除记录", role: .destructive) {
                            isEditing = false
                            showsDeleteConfirmation = true
                        }
                        .accessibilityIdentifier("deleteTransaction")
                    }
                }
            }
            .disabled(operationFinishedOrRunning)
            .scrollDismissesKeyboard(.interactively)
            .onAppear(perform: loadAccounts)
            .navigationTitle(transactionID == nil ? "手动记账" : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(operationFinishedOrRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(transactionID == nil ? "保存" : "保存修改", action: save)
                        .disabled(operationFinishedOrRunning)
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                }
            }
            .onChange(of: draft.type) { previousType, _ in
                draft.moveKnownAccountWhenChangingType(
                    from: previousType, availableAccountIDs: Set(accounts.map(\.id))
                )
                if let category = draft.categories.first {
                    draft.category = category
                }
            }
            .alert(errorTitle, isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "请检查输入后重试。")
            }
            .confirmationDialog("删除这条记录？", isPresented: $showsDeleteConfirmation, titleVisibility: .visible) {
                Button("删除记录", role: .destructive, action: delete)
                    .accessibilityIdentifier("confirmDeleteTransaction")
                Button("取消", role: .cancel) { }
                    .accessibilityIdentifier("cancelDeleteTransaction")
            } message: {
                Text("删除后无法恢复。")
            }
        }
        .interactiveDismissDisabled(operationFinishedOrRunning)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
    }

    private func loadAccounts() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            accountLoadFailed = false
        } catch {
            accountLoadFailed = true
        }
    }

    private func accountName(_ id: UUID) -> String {
        accounts.first { $0.id == id }?.draft.name ?? "原账户不可用（保留关联）"
    }

    @ViewBuilder
    private var financialPreview: some View {
        if let values = try? draft.financialPreview(accountIDs: Set(accounts.map(\.id))) {
            Text("实际个人收支：\(LedgerPresentation.signedAmountText(values.actualAmountCents))")
                .monospacedDigit()
                .accessibilityIdentifier("manualActualPreview")
            if values.movements.isEmpty {
                Text("无 SGD 账户变化")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    Text("\(accountName(movement.accountID))：\(LedgerPresentation.signedAmountText(movement.deltaCents))")
                        .monospacedDigit()
                }
            }
        } else {
            Text(draft.accountSelection == .keepExisting
                 ? "原账户影响尚未确定，保留原记录并等待复核。"
                 : "请先填写有效金额并检查支付方式。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func save() {
        isEditing = false
        do {
            if let transactionID {
                guard try editor.update(id: transactionID, draft: draft, in: modelContext.container) else { return }
            } else {
                guard try saver.save(draft, in: modelContext.container) != nil else { return }
            }
            onSaved()
            dismiss()
        } catch {
            errorTitle = "无法保存"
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
            errorTitle = "删除失败"
            errorMessage = error.localizedDescription
        }
    }
}
