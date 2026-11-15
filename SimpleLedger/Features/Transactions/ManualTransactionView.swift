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
    @State private var showsMovements: Bool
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
        self._showsMovements = State(initialValue: !draft.isPersonal || draft.usesCustomMovements)
        self.onSaved = onSaved
    }

    private var operationFinishedOrRunning: Bool {
        saver.isSaving || saver.savedID != nil || editor.isSaving || editor.isCompleted
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: Binding(
                        get: { draft.isPersonal ? draft.type : .nonPersonalPayment },
                        set: { draft.type = $0 }
                    )) {
                        Text("支出").accessibilityLabel("个人支出").tag(TransactionType.personalExpense)
                        Text("收入").accessibilityLabel("个人收入").tag(TransactionType.personalIncome)
                        Text("资金往来").tag(TransactionType.nonPersonalPayment)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .accessibilityIdentifier("manualType")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if !draft.isPersonal {
                    Section {
                        Picker("用途", selection: $draft.type) {
                            Text("非个人收付").tag(TransactionType.nonPersonalPayment)
                            Text("账户间转账").tag(TransactionType.internalTransfer)
                            Text("余额调整").tag(TransactionType.balanceAdjustment)
                        }
                        .accessibilityIdentifier("manualPurpose")
                    }
                }

                Section {
                    VStack(spacing: 6) {
                        Text(amountTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField("0.00", text: $draft.amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 48, weight: .bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .focused($isEditing)
                            .accessibilityLabel("金额（SGD）")
                            .accessibilityIdentifier("manualAmount")
                            .disabled(!draft.isPersonal)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                }

                Section {
                    if draft.isPersonal {
                        Picker("分类", selection: $draft.category) {
                            ForEach(draft.categories, id: \.self) { category in
                                Text(category.displayName).tag(category)
                            }
                        }
                        .accessibilityIdentifier("manualCategory")
                    }
                    DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                        .accessibilityIdentifier("manualDate")
                    LabeledContent("内容") {
                        TextField("必填", text: $draft.description)
                            .multilineTextAlignment(.trailing)
                            .focused($isEditing)
                            .accessibilityLabel("内容（必填）")
                            .accessibilityIdentifier("manualDescription")
                    }
                    LabeledContent("商家／地点") {
                        TextField("可选", text: $draft.merchantOrLocation)
                            .multilineTextAlignment(.trailing)
                            .focused($isEditing)
                            .accessibilityLabel("商家／地点")
                            .accessibilityIdentifier("manualMerchant")
                    }
                    LabeledContent("备注") {
                        TextField("可选", text: $draft.notes, axis: .vertical)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(1...4)
                            .focused($isEditing)
                            .accessibilityLabel("备注")
                            .accessibilityIdentifier("manualNotes")
                    }
                }

                if draft.isPersonal {
                    Section("支付方式") {
                        PaymentChipFlow(options: paymentOptions, selected: draft.accountSelection) { option in
                            isEditing = false
                            draft.selectPayment(option)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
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
                            Button("账户读取失败，轻点重试", action: loadAccounts)
                        }
                    }
                }

                Section {
                    if let reviewMessage = draft.financialReviewMessage {
                        Text(reviewMessage)
                            .font(.footnote).foregroundStyle(.orange)
                            .accessibilityIdentifier("manualFinancialReview")
                    }
                    if draft.usesCustomMovements {
                        movementFields
                    }
                    financialPreview
                    if draft.isPersonal && draft.accountSelection != .rmb {
                        Toggle("单独填写账户变化", isOn: Binding(
                            get: { draft.usesCustomMovements },
                            set: { draft.setCustomMovements($0) }
                        ))
                        .accessibilityIdentifier("customMovements")
                    }
                } header: {
                    HStack {
                        Text("账户变化")
                        Spacer()
                        if draft.isPersonal && !draft.usesCustomMovements {
                            Text("默认与金额相同")
                        }
                    }
                } footer: {
                    Text(financialHelp)
                }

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
            .navigationTitle(transactionID == nil ? "手动记账" : "编辑交易")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(operationFinishedOrRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(transactionID == nil ? "保存" : "保存修改", action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .disabled(operationFinishedOrRunning)
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                }
            }
            .onChange(of: draft.type) { previousType, _ in
                draft.prepareForTypeChange(
                    from: previousType, availableAccountIDs: Set(accounts.map(\.id))
                )
                if !draft.isPersonal || draft.usesCustomMovements { showsMovements = true }
            }
            .alert(errorTitle, isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "请检查输入后重试。")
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
        .interactiveDismissDisabled(operationFinishedOrRunning)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
    }

    private var amountTitle: String {
        switch draft.type {
        case .personalExpense: "实际个人支出（SGD）"
        case .personalIncome: "实际个人收入（SGD）"
        default: "实际个人收支（SGD）"
        }
    }

    /// Chip options mirror the former payment picker exactly; the accessibility
    /// label keeps the account type so similarly named accounts stay distinct.
    private var paymentOptions: [PaymentChipOption] {
        var options: [PaymentChipOption] = []
        if draft.originalSourceAccountID != nil || draft.originalDestinationAccountID != nil
            || draft.originalFinancials?.movements.isEmpty == false || draft.preservesIndependentMovements {
            options.append(.init(selection: .keepExisting, title: "保留现有账户", label: "保留现有账户"))
        }
        options += accounts.map {
            .init(selection: .account($0.id), title: $0.draft.name,
                  label: "\($0.draft.name) · \($0.draft.type.displayName)")
        }
        options.append(.init(selection: .rmb, title: "人民币支付", label: "人民币支付"))
        options.append(.init(selection: .unspecified, title: "未指定", label: "未指定账户"))
        if draft.usesCustomMovements {
            options.append(.init(selection: .customAccounts, title: "在账户变化中指定", label: "在账户变化中指定"))
        }
        return options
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
        accounts.first { $0.id == id }?.draft.name ?? "原账户已不可用（保留关联）"
    }

    private var financialHelp: String {
        switch draft.type {
        case .personalExpense, .personalIncome:
            return "金额为实际个人收支，均用 SGD。选定账户默认同额增减，可展开单独修改。人民币支付请填写 SGD 等值，不影响 SGD 账户，也不进行换算。"
        case .nonPersonalPayment:
            return "实际个人收支为 0。代他人付款时选择账户减少；收到 SGD 并支付对方人民币，或朋友归还代付款时，选择账户增加。人民币相关信息仅记入备注。"
        case .internalTransfer:
            return "实际个人收支为 0。选择两个不同的 SGD 账户，转出减少、转入增加，金额必须相等。取现和交通卡充值也使用此用途。"
        case .balanceAdjustment:
            return "只记录指定账户增加或减少的差额，实际个人收支为 0。保存后可在账本查看、修改或删除，不会更改初始余额。"
        }
    }

    @ViewBuilder
    private var movementFields: some View {
        ForEach(Array(draft.movementDrafts.enumerated()), id: \.element.id) { index, movement in
            ManualMovementFields(
                movement: Binding(
                    get: { draft.movementDrafts.first { $0.id == movement.id } ?? movement },
                    set: { value in
                        if let position = draft.movementDrafts.firstIndex(where: { $0.id == movement.id }) {
                            draft.movementDrafts[position] = value
                        }
                    }
                ),
                accounts: accounts, index: index, isEditing: $isEditing
            )
            if draft.isPersonal {
                Button("移除账户变化 \(index + 1)", role: .destructive) {
                    draft.movementDrafts.removeAll { $0.id == movement.id }
                }
                .accessibilityIdentifier("movementRemove\(index)")
            }
        }
        if draft.isPersonal && draft.movementDrafts.count < 2 {
            Button {
                draft.movementDrafts.append(ManualMovementDraft())
            } label: {
                Label(draft.movementDrafts.isEmpty ? "添加账户变化" : "添加第二个账户", systemImage: "plus.circle.fill")
            }
            .accessibilityIdentifier("movementAdd")
        }
    }

    @ViewBuilder
    private var financialPreview: some View {
        let result = Result { try draft.financialPreview(accountIDs: Set(accounts.map(\.id))) }
        switch result {
        case let .success(.some(values)):
            LabeledContent("实际个人收支") {
                Text(LedgerPresentation.signedAmountText(values.actualAmountCents)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("manualActualPreview")
            if values.movements.isEmpty {
                Text("无 SGD 账户变化")
                    .foregroundStyle(.secondary)
            } else if !draft.usesCustomMovements {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    LabeledContent(accountName(movement.accountID)) {
                        Text(AmountStyle.compact(movement.deltaCents)).monospacedDigit()
                    }
                }
            }
        case .success(nil):
            Text("原账户影响尚未确定，保留原记录并等待复核。")
                .font(.footnote).foregroundStyle(.secondary)
        case let .failure(error):
            Text(error.localizedDescription)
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

/// A single signed movement editor, shared by every manual financial scenario.
private struct ManualMovementFields: View {
    @Binding var movement: ManualMovementDraft
    let accounts: [AccountSnapshot]
    let index: Int
    @FocusState.Binding var isEditing: Bool

    var body: some View {
        Picker("账户 \(index + 1)", selection: $movement.accountID) {
            Text("请选择 SGD 账户").tag(nil as UUID?)
            if let id = movement.accountID, !accounts.contains(where: { $0.id == id }) {
                Text("原账户不可用，请重新选择").tag(Optional(id))
            }
            ForEach(accounts) { account in
                Text("\(account.draft.name) · \(account.draft.type.displayName)")
                    .tag(Optional(account.id))
            }
        }
        .accessibilityIdentifier("movementAccount\(index)")
        LabeledContent("变化金额（SGD）") {
            TextField("例如 20.00", text: $movement.amountText)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($isEditing)
                .accessibilityIdentifier("movementAmount\(index)")
        }
        Toggle("减少账户余额", isOn: Binding(
            get: { movement.amountText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-") },
            set: { negative in
                var amount = movement.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
                if amount.hasPrefix("-") || amount.hasPrefix("+") { amount.removeFirst() }
                movement.amountText = (negative ? "-" : "") + amount
            }
        ))
        .accessibilityIdentifier("movementNegative\(index)")
        Text(movement.amountText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-")
             ? "此账户减少" : "此账户增加")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct PaymentChipOption: Identifiable {
    let selection: ManualAccountSelection
    let title: String
    let label: String
    var id: String { label + "\(selection)" }
}

/// A wrapping row of capsule choices for the payment method.
private struct PaymentChipFlow: View {
    let options: [PaymentChipOption]
    let selected: ManualAccountSelection
    let choose: (ManualAccountSelection) -> Void

    var body: some View {
        ChipLayout(spacing: 8) {
            ForEach(options) { option in
                let isSelected = option.selection == selected
                Button { choose(option.selection) } label: {
                    Text(option.title)
                        .font(.body)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// Minimal flow layout: places subviews left to right, wrapping lines.
private struct ChipLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0; y += lineHeight + spacing; lineHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += lineHeight + spacing; lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
