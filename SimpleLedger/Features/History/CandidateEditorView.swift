import SwiftData
import SwiftUI

/// The form owns only a value draft; cancel, dismissal and app closure never post money.
struct CandidateEditorView: View {
    let session: CandidateEditingSession
    /// 不记这笔 in place of 删除此笔: only from the card of the chat (Beta 版).
    var skip: Skip?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CandidateEditDraft
    @State private var store = CandidateReviewStore()
    @State private var accounts: [AccountSnapshot] = []
    /// 3.0 candidates pick an account (group); the line follows the currency.
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var accountLoadFailed = false
    @State private var showsMovements: Bool
    @State private var sameAsActual: Bool
    @State private var saved = false
    @State private var errorMessage: String?
    @State private var confirmsDelete = false
    @State private var picksOutsideCurrency = false
    @Environment(\.isBeta) private var isBeta
    @State private var confirmsDiscard = false
    /// How the draft looked when the form opened.
    @State private var openedState: [String]?
    @FocusState private var isEditing: Bool

    /// Only the AI's doubts need a tick; field reminders clear when filled (2.3).
    private var doubts: [String] { draft.ambiguities.filter { !CandidateIssueText.isFieldCheck($0) } }

    struct Skip {
        /// What becomes of the original, asked before it happens.
        let message: String
        let action: () throws -> Void
    }

    init(session: CandidateEditingSession, skip: Skip? = nil) {
        self.session = session
        self.skip = skip
        _draft = State(initialValue: session.draft)
        _showsMovements = State(initialValue: !session.draft.movementDrafts.isEmpty)
        _sameAsActual = State(initialValue: session.draft.movementDrafts.count == 1
            && session.draft.movementDrafts[0].amountText == session.draft.actualAmountText
            && (session.draft.type == .personalExpense || session.draft.type == .personalIncome))
    }

    private var categories: [TransactionCategory] {
        switch draft.type {
        case .personalExpense: TransactionCategory.expenseCategories
        case .personalIncome: TransactionCategory.incomeCategories
        default: []
        }
    }

    private var isPersonal: Bool { draft.type == .personalExpense || draft.type == .personalIncome }
    /// The amounts' currency (pre-3.0 candidates: SGD).
    private var code: String { draft.currency ?? CurrencyTable.legacyCode }
    private var hasCurrency: Bool { draft.currency != nil }
    /// 提示词 1.0: a 3.0 candidate can also be a 兑换／转账 or a 资金往来.
    private var types: [TransactionType] {
        hasCurrency ? [.personalExpense, .personalIncome, .internalTransfer, .nonPersonalPayment]
            : TransactionType.allCases
    }
    private var isTransfer: Bool { hasCurrency && draft.type == .internalTransfer }

    private func typeName(_ type: TransactionType) -> String {
        guard hasCurrency else { return LedgerPresentation.typeName(type) }
        switch type {
        case .internalTransfer: return String(localized: "兑换／转账")
        case .nonPersonalPayment: return String(localized: "资金往来（代付、还钱）")
        default: return LedgerPresentation.typeName(type)
        }
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    Text("仅保存候选，不会入账。可先保存未补齐的内容，确认入账前需通过全部校验。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                transactionFields
                paymentFields
                if !doubts.isEmpty {
                    Section("逐项待补充或复核") {
                        ForEach(Array(doubts.enumerated()), id: \.offset) { _, reason in
                            Text(verbatim: AppText.display(reason))
                        }
                        Toggle("已逐项核对并解决以上疑问", isOn: $draft.resolvesAmbiguities)
                            .accessibilityIdentifier("candidateResolveIssues")
                        Text("请先修正或补充相关字段。勾选并保存后，缺失或不一致的内容仍会阻止入账。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("可选信息") {
                    TextField("商家／地点", text: $draft.merchantOrLocation)
                        .focused($isEditing).accessibilityIdentifier("candidateMerchant")
                    TextField("备注", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5).focused($isEditing).accessibilityIdentifier("candidateNotes")
                }
                Section("原文") {
                    Text(verbatim: session.source.originalText).textSelection(.enabled)
                    // 3.3: the friendly time; the exact one stays for VoiceOver.
                    Text(RawEntryHistoryPresentation.friendlyTimeText(session.source.createdAt))
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityValue(RawEntryHistoryPresentation.timestampText(session.source.createdAt))
                }
                if skip != nil {
                    Section {
                        Button("不记这笔", role: .destructive) { confirmsDelete = true }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("candidateSkip")
                    }
                } else if !session.isNew {
                    Section {
                        Button("删除此笔", role: .destructive) { confirmsDelete = true }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("candidateDeleteInEditor")
                    } footer: {
                        Text("仅删除 AI 解析出的此笔，原文及同一原文的其他笔均保留，不影响账本。").pageNote()
                    }
                }
            }
            .disabled(saved)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(session.isNew ? "添加候选" : "编辑候选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).accessibilityIdentifier("candidateCancelEdit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存候选", action: save).disabled(saved)
                        .accessibilityIdentifier("candidateSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                }
            }
            .onAppear {
                loadAccounts()
                if openedState == nil { openedState = draft.editState }
            }
            .discardConfirmation(isPresented: $confirmsDiscard) { dismiss() }
            .onChange(of: draft.type) { _, _ in
                if let category = draft.category, !categories.contains(category) { draft.category = nil }
                if !isPersonal { sameAsActual = false }
                draft.applyTypeRules()
                if isTransfer { showsMovements = true }
                syncAccountCurrency()
            }
            .onChange(of: draft.movementDrafts.map(\.accountID)) { _, _ in syncAccountCurrency() }
            .onChange(of: draft.actualAmountText) { _, text in
                if sameAsActual && isPersonal && draft.movementDrafts.count == 1 {
                    draft.movementDrafts[0].amountText = text
                }
            }
            .alert("删除此笔？", isPresented: Binding(get: { confirmsDelete && skip == nil }, set: { confirmsDelete = $0 })) {
                Button("取消", role: .cancel) { }
                Button("删除", role: .destructive, action: removeCandidate)
                    .accessibilityIdentifier("candidateConfirmDelete")
            } message: {
                Text("将删除“\(draft.description.isEmpty ? String(localized: "这一笔") : draft.description)”。原文和其他笔会保留，不影响账本。")
            }
            .alert("不记这笔？", isPresented: Binding(get: { confirmsDelete && skip != nil }, set: { confirmsDelete = $0 }),
                   presenting: skip) { skip in
                Button("取消", role: .cancel) { }
                Button("不记这笔", role: .destructive) { run(skip) }
                    .accessibilityIdentifier("candidateConfirmSkip")
            } message: { Text(verbatim: $0.message) }
            .alert("无法保存候选", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? String(localized: "输入内容已保留，请检查后重试。")) }
        }
        .interactiveDismissDisabled(hasUnsavedInput)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    private var hasUnsavedInput: Bool {
        !saved && (openedState.map { $0 != draft.editState } ?? false)
    }

    private func cancel() {
        isEditing = false
        if hasUnsavedInput { confirmsDiscard = true } else { dismiss() }
    }

    private var transactionFields: some View {
        Section("交易信息") {
            Toggle("日期已确定", isOn: Binding(
                get: { draft.date != nil },
                set: { draft.date = $0 ? LedgerClock.day(of: session.source.createdAt) : nil }
            ))
            .accessibilityIdentifier("candidateHasDate")
            if draft.date != nil {
                DatePicker("日期", selection: Binding(
                    get: { draft.date ?? session.source.createdAt }, set: { draft.date = $0 }
                ), displayedComponents: .date)
                .accessibilityIdentifier("candidateDate")
            }
            Picker("类型／用途", selection: $draft.type) {
                Text("待确认").tag(Optional<TransactionType>.none)
                ForEach(types, id: \.self) { type in
                    Text(typeName(type)).tag(Optional(type))
                }
            }
            .accessibilityIdentifier("candidateType")
            if hasCurrency {
                Picker("币种", selection: Binding(get: { code }, set: { draft.setCurrency($0); syncAccountCurrency() })) {
                    ForEach(CurrencyTable.all) { currency in
                        Text("\(currency.localizedName) \(currency.code)").tag(currency.code)
                    }
                    if OutsideCurrencyTable.contains(code) { Text("\(CurrencyTable.localizedName(code)) \(code)").tag(code) }
                }
                .accessibilityIdentifier("candidateCurrency")
                if isBeta, isPersonal {
                    Button("其他币种") { picksOutsideCurrency = true }
                        .accessibilityIdentifier("candidateOutsideCurrency")
                        .sheet(isPresented: $picksOutsideCurrency) {
                            OutsideCurrencyPicker { draft.setCurrency($0); syncAccountCurrency() }
                        }
                }
            }
            if !categories.isEmpty {
                Picker("分类", selection: $draft.category) {
                    Text("待补充").tag(Optional<TransactionCategory>.none)
                    ForEach(categories, id: \.self) { category in
                        Text(category.localizedName).tag(Optional(category))
                    }
                }
                .accessibilityIdentifier("candidateCategory")
            }
            TextField("内容（必填）", text: $draft.description)
                .focused($isEditing).accessibilityIdentifier("candidateDescription")
            if hasCurrency && !isPersonal && draft.type != nil {
                Text(isTransfer ? "兑换／转账不算收入或支出，金额在下面的转出、转入里填；一边空着时确认后进「待补充」。"
                     : "资金往来（替别人付钱、朋友还钱）不算收入或支出，只动下面选的账户；不选账户就不动余额。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                CandidateSignedAmountField(
                    title: String(localized: "实际个人收支（\(code)）"), text: $draft.actualAmountText,
                    defaultNegative: draft.type == .personalExpense, identifier: "candidateActual", isEditing: $isEditing)
                if !isPersonal && draft.type != nil && !hasCurrency {
                    Button("设为无个人收支（0）") { draft.actualAmountText = "0.00" }
                        .accessibilityIdentifier("candidateSetZero")
                }
                Text(hasCurrency ? "支出为负数、收入为正数。未知金额请留空。"
                     : "支出为负数、收入为正数；无个人收支为 0。未知金额请留空，人民币支付请填写自己确认的 SGD 等值。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var paymentFields: some View {
        if isTransfer {
            Section {
                movementFields
            } header: {
                Text("转出和转入")
            } footer: {
                Text("转出账户里要有这个币种；转入的现金或银行卡没有这个币种时，确认后会自动加上。").pageNote()
            }
        } else {
            standardPaymentFields
        }
    }

    private var standardPaymentFields: some View {
        Section {
            Picker("支付方式", selection: Binding(
                get: { draft.paymentMethod },
                set: { method in
                    draft.selectPayment(method)
                    sameAsActual = false
                    if method == .sgdAccount {
                        if draft.movementDrafts.isEmpty {
                            draft.movementDrafts.append(ManualMovementDraft(amountText: isPersonal ? draft.actualAmountText : ""))
                            sameAsActual = isPersonal
                        }
                        showsMovements = true
                    }
                }
            )) {
                Text("未指定账户").tag(Optional<PaymentMethod>.none)
                Text(hasCurrency ? "账户" : "SGD 账户").tag(Optional(PaymentMethod.sgdAccount))
                if !hasCurrency || draft.paymentMethod == .rmb {
                    Text("人民币支付").tag(Optional(PaymentMethod.rmb))
                }
            }
            .accessibilityIdentifier("candidatePayment")
            if draft.paymentMethod == .rmb {
                Text("按已确认的 SGD 等值计入，不进行换算，也不影响 SGD 账户余额。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if accountLoadFailed {
                Button("账户读取失败，轻点重试", action: loadAccounts)
            }
            if draft.paymentMethod == .sgdAccount || !draft.movementDrafts.isEmpty {
                DisclosureGroup("账户变化", isExpanded: $showsMovements) {
                    // 3.2: amounts in two currencies are never "the same".
                    if isPersonal && draft.movementDrafts.count == 1 && !draft.hasCrossCurrencyMovement {
                        Toggle("账户变化与实际收支同额", isOn: Binding(
                            get: { sameAsActual },
                            set: { value in
                                sameAsActual = value
                                if value { draft.movementDrafts[0].amountText = draft.actualAmountText }
                            }
                        ))
                        .accessibilityIdentifier("candidateSameAmount")
                    }
                    movementFields
                }
            }
        } footer: {
            Text(hasCurrency
                 ? "账户里没有这个币种时：银行卡、交通卡和“其他”账户的变化按账户自己的币种填（比如微信是人民币，就填实际扣了多少人民币）；不知道可以先空着，确认后进“待补充”，之后再填。现金账户收入会自动加这个币种，支出不能记。未选择账户时不会自动分配。"
                 : "只选择已有 SGD 账户；最多两条变化，增加为正、减少为负。账户间转账须选择两个不同账户，一减一增且金额相等。未选择账户时不会自动分配。").pageNote()
        }
    }

    @ViewBuilder
    private var movementFields: some View {
        ForEach(Array(draft.movementDrafts.enumerated()), id: \.element.id) { index, movement in
            let endName = isTransfer ? (index == 0 ? String(localized: "转出账户") : String(localized: "转入账户")) : String(localized: "账户 \(index + 1)")
            Picker(endName, selection: movementBinding(movement).accountID) {
                Text("待选择").tag(Optional<UUID>.none)
                if let id = movement.accountID, !accountChoices.contains(where: { $0.id == id }) {
                    Text("原账户不可用").tag(Optional(id))
                }
                ForEach(accountChoices, id: \.id) { account in
                    Text("\(account.name) · \(account.type.localizedName)").tag(Optional(account.id))
                }
            }
            .accessibilityIdentifier("candidateMovementAccount\(index)")
            if isTransfer && index == 1 {
                Picker("转入币种", selection: Binding(get: { draft.currency(ofMovement: 1) },
                                                   set: { draft.setSecondCurrency($0) })) {
                    ForEach(CurrencyTable.all) { currency in
                        Text("\(currency.localizedName) \(currency.code)").tag(currency.code)
                    }
                }
                .accessibilityIdentifier("candidateSecondCurrency")
            }
            CandidateSignedAmountField(
                title: movementAmountTitle(index: index, isTransfer: isTransfer, currency: draft.currency(ofMovement: index)), text: movementBinding(movement).amountText,
                defaultNegative: index == 0, identifier: "candidateMovementAmount\(index)", isEditing: $isEditing)
                .disabled(sameAsActual && isPersonal && draft.movementDrafts.count == 1)
            if !isTransfer {
                Button("移除账户变化 \(index + 1)", role: .destructive) {
                    draft.movementDrafts.removeAll { $0.id == movement.id }
                    sameAsActual = false
                }
                .accessibilityIdentifier("candidateMovementRemove\(index)")
            }
        }
        if draft.movementDrafts.count < (draft.type == .nonPersonalPayment && hasCurrency ? 1 : 2), !isTransfer {
            Button("添加账户变化") {
                draft.movementDrafts.append(ManualMovementDraft())
                sameAsActual = false
            }
            .accessibilityIdentifier("candidateMovementAdd")
        }
    }

    private var accountChoices: [(id: UUID, name: String, type: SGDAccountType)] {
        hasCurrency ? groups.map { ($0.id, $0.name, $0.type) } : accounts.map { ($0.id, $0.name, $0.type) }
    }

    private func movementAmountTitle(index: Int, isTransfer: Bool, currency: String) -> String {
        guard isTransfer else { return String(localized: "账户 \(index + 1) 变化（\(currency)）") }
        return index == 0 ? String(localized: "转出金额（\(currency)）") : String(localized: "转入金额（\(currency)）")
    }

    private func movementBinding(_ row: ManualMovementDraft) -> Binding<ManualMovementDraft> {
        Binding(get: { draft.movementDrafts.first { $0.id == row.id } ?? row }, set: { value in
            if let index = draft.movementDrafts.firstIndex(where: { $0.id == row.id }) {
                draft.movementDrafts[index] = value
            }
        })
    }

    private func loadAccounts() {
        do {
            // Pre-3.0 candidates use SGD rows; 3.0 candidates pick an account.
            accounts = try AccountStore.load(in: modelContext.container).filter { $0.currency == CurrencyTable.legacyCode }
            groups = try AccountStore.groups(in: modelContext.container)
            accountLoadFailed = false
            syncAccountCurrency()
        }
        catch { accountLoadFailed = true }
    }

    /// 3.2: the account change follows the chosen account's currency; going
    /// cross-currency turns "same amount" off, coming back turns it on.
    private func syncAccountCurrency() {
        let wasCross = draft.hasCrossCurrencyMovement
        let before = draft.secondCurrency
        draft.syncAccountCurrency(groups: groups)
        guard draft.secondCurrency != before else { return }
        if draft.hasCrossCurrencyMovement {
            sameAsActual = false
        } else if wasCross, isPersonal, draft.movementDrafts.count == 1 {
            sameAsActual = true
            draft.movementDrafts[0].amountText = draft.actualAmountText
        }
    }

    private func removeCandidate() {
        guard !saved else { return }
        do {
            try store.removeCandidate(groupID: session.groupID, expectedRevision: session.revision,
                                      candidateID: draft.id, in: modelContext.container)
            saved = true
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func run(_ skip: Skip) {
        guard !saved else { return }
        do {
            try skip.action()
            saved = true
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        guard !saved else { return }
        isEditing = false
        do {
            try store.saveCandidate(groupID: session.groupID, expectedRevision: session.revision,
                                    draft: draft, in: modelContext.container)
            saved = true
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Sign controls allow ordinary decimal-pad input without floating-point conversion.
private struct CandidateSignedAmountField: View {
    let title: String
    @Binding var text: String
    let defaultNegative: Bool
    let identifier: String
    let isEditing: FocusState<Bool>.Binding
    @State private var negative: Bool

    init(title: String, text: Binding<String>, defaultNegative: Bool, identifier: String,
         isEditing: FocusState<Bool>.Binding) {
        self.title = title
        _text = text
        self.defaultNegative = defaultNegative
        self.identifier = identifier
        self.isEditing = isEditing
        _negative = State(initialValue: text.wrappedValue.isEmpty ? defaultNegative : text.wrappedValue.hasPrefix("-"))
    }

    var body: some View {
        LabeledContent {
            AmountTextField(String(localized: "待补充"), text: Binding(
                get: { magnitude(text) },
                set: { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("-") || trimmed.hasPrefix("+") {
                        negative = trimmed.hasPrefix("-")
                        text = trimmed
                    } else {
                        text = trimmed.isEmpty ? "" : (negative ? "-" : "") + trimmed
                    }
                }
            ), allowsSign: true)
            .multilineTextAlignment(.trailing)
            .focused(isEditing).accessibilityIdentifier(identifier)
        } label: {
            // 3.3: the title keeps its full width; the field takes the rest.
            Text(title).fixedSize(horizontal: true, vertical: false)
        }
        Picker("金额方向", selection: Binding(get: { negative }, set: { value in
            negative = value
            if !text.isEmpty { text = (value ? "-" : "") + magnitude(text) }
        })) {
            Text("负数（−）").tag(true)
            Text("正数／零（＋）").tag(false)
        }
        .pickerStyle(.segmented).accessibilityIdentifier(identifier + "Sign")
        .onChange(of: text) { _, value in
            if !value.isEmpty { negative = value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-") }
        }
        .onChange(of: defaultNegative) { _, value in
            if text.isEmpty { negative = value }
        }
    }

    private func magnitude(_ value: String) -> String {
        if value.hasPrefix("-") || value.hasPrefix("+") { return String(value.dropFirst()) }
        return value
    }
}
