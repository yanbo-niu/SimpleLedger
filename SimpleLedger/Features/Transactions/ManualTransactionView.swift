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
    @State private var showsMovements: Bool
    /// 3.0 内部修正（2026-11-27）：新记账的第三个类型「兑换／转账」，页面原地换成从／到表单。
    @State private var isExchange = false
    @State private var exchangeDraft: ExchangeDraft
    @State private var exchangeSaver = ExchangeSaver()
    @State private var notice: String?
    @FocusState private var isEditing: Bool

    let transactionID: UUID?
    /// 3.0「按原文记账」（2026-11-29）：照着这条未转录原文自己填；保存后原文移到「已入账」。
    let source: RawEntrySourceSnapshot?
    let onSaved: () -> Void
    /// Receives "已为 X 添加 JPY" when an exchange saved here added a currency line.
    let onNotice: (String) -> Void

    init(
        transactionID: UUID? = nil,
        draft: ManualTransactionDraft = ManualTransactionDraft(),
        source: RawEntrySourceSnapshot? = nil,
        onSaved: @escaping () -> Void,
        onNotice: @escaping (String) -> Void = { _ in }
    ) {
        self.transactionID = transactionID
        self.source = source
        var draft = draft
        var exchange = ExchangeDraft()
        if let source, transactionID == nil {
            // The date defaults to the day the memo was saved, as AI transcription does.
            draft.date = LedgerTransaction.transactionCalendar.startOfDay(for: source.createdAt)
            exchange.date = draft.date
        }
        self._draft = State(initialValue: draft)
        self._exchangeDraft = State(initialValue: exchange)
        self._showsMovements = State(initialValue: !draft.isPersonal || draft.usesCustomMovements)
        self.onSaved = onSaved
        self.onNotice = onNotice
    }

    private var operationFinishedOrRunning: Bool {
        saver.isSaving || saver.savedID != nil || editor.isSaving || editor.isCompleted
            || exchangeSaver.isSaving || exchangeSaver.isCompleted
    }

    private enum EntryKind: Hashable { case expense, income, exchange }

    private var entryKind: Binding<EntryKind> {
        Binding(
            get: { isExchange ? .exchange : (draft.type == .personalIncome ? .income : .expense) },
            set: { kind in
                isEditing = false
                isExchange = kind == .exchange
                if kind == .expense { draft.type = .personalExpense }
                if kind == .income { draft.type = .personalIncome }
            })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let source {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("原文 · \(RawEntryHistoryPresentation.friendlyTimeText(source.createdAt))")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(verbatim: source.originalText)
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("manualSourceText")
                    }
                }
                // 3.0 (PROPOSAL 3.4A, 用户确认): new entries are expense, income
                // or 兑换／转账 (2026-11-27; editing keeps expense／income). A
                // stored special record (such as a balance adjustment) keeps
                // its own type when edited.
                if draft.isPersonal {
                    Section {
                        Picker("类型", selection: entryKind) {
                            Text("支出").accessibilityLabel("个人支出").tag(EntryKind.expense)
                            Text("收入").accessibilityLabel("个人收入").tag(EntryKind.income)
                            if transactionID == nil {
                                Text(String(localized: "segment.exchange", defaultValue: "兑换／转账")).accessibilityLabel("兑换／转账").tag(EntryKind.exchange)
                            }
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.large)
                        .accessibilityIdentifier("manualType")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                } else {
                    Section {
                        LabeledContent("用途", value: LedgerPresentation.typeName(draft.type))
                            .accessibilityIdentifier("manualPurpose")
                    }
                }

                if isExchange {
                    TransferFormSections(draft: $exchangeDraft, groups: groups, focused: $isEditing)
                } else {
                Section {
                    VStack(spacing: 6) {
                        Text(amountTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            AmountTextField("0.00", text: $draft.amountText, currency: draft.currency)
                                .multilineTextAlignment(.center)
                                .font(.system(size: 48, weight: .bold))
                                .monospacedDigit()
                                .minimumScaleFactor(0.5)
                                .fixedSize(horizontal: true, vertical: false)
                                .focused($isEditing)
                                .accessibilityLabel("金额（\(draft.currency)）")
                                .accessibilityIdentifier("manualAmount")
                                .disabled(!draft.isPersonal)
                            currencyMenu
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    if transactionID != nil, let card = chargeCard {
                        chargeRow(card)
                    }
                }

                Section {
                    if draft.isPersonal {
                        Picker("分类", selection: $draft.category) {
                            ForEach(draft.categories, id: \.self) { category in
                                Text(category.localizedName).tag(category)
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
                        currencyNotice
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
                }

                if source != nil {
                    Section {
                    } footer: {
                        Text("日期默认是这条记录保存的那一天，币种跟所在地。保存后这条记录移到「已入账」，不再出现在未转录里，也不会再被「全部转录」处理。")
                            .accessibilityIdentifier("manualSourceFooter")
                    }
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
            .navigationTitle(transactionID != nil ? "编辑交易" : (source == nil ? "手动记账" : "按原文记账"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(operationFinishedOrRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(transactionID == nil ? "保存" : "保存修改", action: isExchange ? saveExchange : save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .disabled(operationFinishedOrRunning
                                  || (isExchange ? !exchangeDraft.hasAnyAmount : isBlockedByCurrency))
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                        .accessibilityIdentifier("keyboardDone")
                }
            }
            .onChange(of: draft.type) { previousType, _ in
                draft.prepareForTypeChange(
                    from: previousType, availableAccountIDs: Set(accounts.map(\.id))
                )
                if !draft.isPersonal || draft.usesCustomMovements { showsMovements = true }
                remapAccountForCurrency()
            }
            .onChange(of: draft.currency) { _, _ in remapAccountForCurrency() }
            .sheet(item: $exchangeItem) { item in
                TransferView(draft: item.draft, onSaved: { loadAccounts() }, onNotice: { notice = $0 })
            }
            .noticeToast($notice)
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
        .interactiveDismissDisabled(operationFinishedOrRunning)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    private var amountTitle: String {
        switch draft.type {
        case .personalExpense: chargeCard == nil ? String(localized: "实际个人支出") : String(localized: "实际个人支出（原金额）")
        case .personalIncome: chargeCard == nil ? String(localized: "实际个人收入") : String(localized: "实际个人收入（原金额）")
        default: String(localized: "实际个人收支")
        }
    }

    /// The currency capsule beside the amount (design 02).
    private var currencyMenu: some View {
        Menu {
            ForEach(CurrencyTable.all) { currency in
                Button("\(currency.localizedName) \(currency.code)") { draft.currency = currency.code }
            }
        } label: {
            HStack(spacing: 4) {
                Text(draft.currency).font(.headline)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassEffect(.regular, in: Capsule())
        }
        .accessibilityLabel("币种 \(draft.currency)")
        .accessibilityIdentifier("manualCurrency")
    }

    /// The selected account when it lacks the record's currency.
    private var accountLackingCurrency: AccountGroupSnapshot? {
        guard case let .newCurrencyLine(groupID) = draft.accountSelection else { return nil }
        return groups.first { $0.id == groupID }
    }

    /// Spending from a cash account without the currency, or any record in
    /// another currency on a single-currency account (2026-11-23).
    private var isBlockedByCurrency: Bool {
        guard let group = accountLackingCurrency else { return false }
        return group.type.isSingleCurrency || draft.type != .personalIncome
    }

    /// The bank card (and its charge line's currency) when this record waits
    /// for, or holds, the card's actual charge.
    private var chargeCard: (group: AccountGroupSnapshot, currency: String)? {
        guard case let .cardCharge(line) = draft.accountSelection,
              let group = groups.first(where: { $0.lines.contains { $0.id == line } }),
              let currency = group.lines.first(where: { $0.id == line })?.currency else { return nil }
        return (group, currency)
    }

    /// Design 08: "实际扣款" under the amount, in the card's primary currency.
    /// Empty shows a red "未补充"; saving empty keeps the record 待补充.
    private func chargeRow(_ card: (group: AccountGroupSnapshot, currency: String)) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("实际扣款")
                Text("\(card.group.name) · 主币种 \(card.currency)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(card.currency).foregroundStyle(.secondary)
            AmountTextField("", text: $draft.actualChargeText,
                            prompt: Text("未补充").foregroundStyle(.red), currency: card.currency)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold)).monospacedDigit()
                .frame(maxWidth: 130)
                .focused($isEditing)
                .accessibilityLabel("实际扣款（\(card.currency)）")
                .accessibilityIdentifier("manualActualCharge")
        }
    }

    @ViewBuilder
    private var currencyNotice: some View {
        if transactionID == nil, let card = chargeCard {
            Text("\(card.group.name)里没有 \(draft.currency)。照常保存，这笔会放进「待补充」，之后再填实际扣了多少\(CurrencyTable.localizedName(card.currency))。")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("manualCurrencyNotice")
        }
        if let group = accountLackingCurrency {
            if group.type.isSingleCurrency {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text("\(group.name)只有 \(group.lines.first?.currency ?? "") 一个币种，不能记 \(draft.currency)。请换一个账户，或改币种。")
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("manualCurrencyNotice")
            } else if draft.type == .personalIncome {
                Text("保存后会给\(group.name)加上 \(draft.currency)。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("manualCurrencyNotice")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text("\(group.name)里没有 \(draft.currency)，不能记这笔支出。请先记一笔兑换。")
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("manualCurrencyNotice")
                Button("去兑换") {
                    var exchange = ExchangeDraft(currency: draft.currency)
                    exchange.to.groupID = group.id
                    exchangeItem = IdentifiedExchange(draft: exchange)
                }
                .accessibilityIdentifier("manualGoExchange")
            }
        }
    }

    /// The chip for an account maps to its line in the record's currency, or
    /// marks the account as lacking that currency.
    private func selection(for group: AccountGroupSnapshot) -> ManualAccountSelection {
        switch AccountLineResolver.resolve(group, currency: draft.currency, incoming: draft.type == .personalIncome) {
        case let .line(id): .account(id)
        case .bankWithoutCurrency:
            AccountLineResolver.primaryLine(of: group).map { .cardCharge($0) } ?? .newCurrencyLine(group.id)
        case .newLine, .blockedNoCurrency: .newCurrencyLine(group.id)
        }
    }

    /// After the currency or direction changes, keep the same account chosen.
    private func remapAccountForCurrency() {
        let groupID: UUID?
        switch draft.accountSelection {
        case let .account(id), let .cardCharge(id): groupID = accounts.first { $0.id == id }?.groupID
        case let .newCurrencyLine(id): groupID = id
        default: groupID = nil
        }
        guard let groupID, let group = groups.first(where: { $0.id == groupID }) else { return }
        let updated = selection(for: group)
        if updated != draft.accountSelection { draft.selectPayment(updated) }
    }

    /// Chip options mirror the former payment picker exactly; the accessibility
    /// label keeps the account type so similarly named accounts stay distinct.
    private var paymentOptions: [PaymentChipOption] {
        var options: [PaymentChipOption] = []
        if draft.originalSourceAccountID != nil || draft.originalDestinationAccountID != nil
            || draft.originalFinancials?.movements.isEmpty == false || draft.preservesIndependentMovements {
            options.append(.init(selection: .keepExisting, title: String(localized: "保留现有账户"), label: String(localized: "保留现有账户")))
        }
        options += groups.map {
            .init(selection: selection(for: $0), title: $0.name,
                  label: "\($0.name) · \($0.type.localizedName)")
        }
        // 3.0: CNY is a real currency now; only an old RMB-payment record
        // keeps this choice (用户确认).
        if draft.originalFinancials?.paymentMethod == .rmb || draft.accountSelection == .rmb {
            options.append(.init(selection: .rmb, title: String(localized: "人民币支付"), label: String(localized: "人民币支付")))
        }
        options.append(.init(selection: .unspecified, title: String(localized: "未指定"), label: String(localized: "未指定账户")))
        if draft.usesCustomMovements {
            options.append(.init(selection: .customAccounts, title: String(localized: "在账户变化中指定"), label: String(localized: "在账户变化中指定")))
        }
        return options
    }

    private func loadAccounts() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            groups = try AccountStore.groups(in: modelContext.container)
            accountNames = try AccountStore.names(in: modelContext.container)
            accountLoadFailed = false
            remapAccountForCurrency()
        } catch {
            accountLoadFailed = true
        }
    }

    private func accountName(_ id: UUID) -> String {
        accountNames[id] ?? String(localized: "原账户已不可用（保留关联）")
    }

    private var financialHelp: String {
        switch draft.type {
        case .personalExpense, .personalIncome:
            return String(localized: "金额为实际个人收支，币种在金额右边选。选定账户默认同额增减，可展开单独修改。不做任何换算。")
        case .nonPersonalPayment:
            return String(localized: "实际个人收支为 0，只动你的一个账户：代他人付款时选择账户减少；收到别人的钱或朋友归还代付款时，选择账户增加。钱的两头都是你自己的账户时，请在记账页选“兑换／转账”。")
        case .internalTransfer:
            return String(localized: "这是一笔兑换／转账，请在“兑换／转账”页里修改。")
        case .balanceAdjustment:
            return String(localized: "只记录指定账户增加或减少的差额，实际个人收支为 0。保存后可在账本查看、修改或删除，不会更改初始余额。")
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
                accounts: accounts.filter { $0.currency == draft.currency }, index: index,
                currency: draft.currency, isEditing: $isEditing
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
                Text(Money.displaySigned(values.actualAmountCents, currency: draft.currency)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("manualActualPreview")
            if values.movements.isEmpty {
                Text("无账户变化")
                    .foregroundStyle(.secondary)
            } else if !draft.usesCustomMovements {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    LabeledContent(accountName(movement.accountID)) {
                        Text(AmountStyle.compact(movement.deltaCents, currency: draft.currency)).monospacedDigit()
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
        draft.chargeCurrency = chargeCard?.currency
        do {
            if let transactionID {
                guard try editor.update(id: transactionID, draft: draft, in: modelContext.container) else { return }
            } else {
                guard try saver.save(draft, source: source, in: modelContext.container) != nil else { return }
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
            guard try exchangeSaver.save(exchangeDraft, source: source, in: modelContext.container) != nil else { return }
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

/// A single signed movement editor, shared by every manual financial scenario.
private struct ManualMovementFields: View {
    @Binding var movement: ManualMovementDraft
    let accounts: [AccountSnapshot]
    let index: Int
    let currency: String
    @FocusState.Binding var isEditing: Bool

    var body: some View {
        Picker("账户 \(index + 1)", selection: $movement.accountID) {
            Text("请选择 \(currency) 账户").tag(nil as UUID?)
            if let id = movement.accountID, !accounts.contains(where: { $0.id == id }) {
                Text("原账户不可用，请重新选择").tag(Optional(id))
            }
            ForEach(accounts) { account in
                Text("\(account.name) · \(account.type.localizedName)")
                    .tag(Optional(account.id))
            }
        }
        .accessibilityIdentifier("movementAccount\(index)")
        LabeledContent("变化金额（\(currency)）") {
            AmountTextField(String(localized: "例如 20.00"), text: $movement.amountText, currency: currency, allowsSign: true)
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

/// Sheet item wrapper for the "去兑换" exchange draft.
private struct IdentifiedExchange: Identifiable {
    let id = UUID()
    let draft: ExchangeDraft
}
