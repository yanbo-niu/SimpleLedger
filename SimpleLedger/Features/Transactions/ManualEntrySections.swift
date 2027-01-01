import SwiftUI

/// The form of one record (type, amount, details, payment, account change),
/// as sections inside the caller's Form. 3.1: moved out of
/// `ManualTransactionView` unchanged so「按原文记账」can show several of them.
/// `choice` (按原文记账 only): category and payment start unchosen;
/// `missing` marks the fields a blocked save found empty (design 05c).
struct ManualEntrySections: View {
    @Binding var draft: ManualTransactionDraft
    @Binding var isExchange: Bool
    @Binding var exchangeDraft: ExchangeDraft
    let transactionID: UUID?
    let accounts: [AccountSnapshot]
    let groups: [AccountGroupSnapshot]
    let accountNames: [UUID: String]
    let accountLoadFailed: Bool
    let reloadAccounts: () -> Void
    let openExchange: (ExchangeDraft) -> Void
    var isEditing: FocusState<Bool>.Binding
    var choice: Binding<NoteEntryChoice>?
    var missing: Set<NoteEntryField> = []
    @Environment(\.isBeta) private var isBeta
    @State var picksOutsideCurrency = false

    enum EntryKind: Hashable { case expense, income, exchange }

    var entryKind: Binding<EntryKind> {
        Binding(
            get: { isExchange ? .exchange : (draft.type == .personalIncome ? .income : .expense) },
            set: { kind in
                isEditing.wrappedValue = false
                isExchange = kind == .exchange
                if kind == .expense { draft.type = .personalExpense }
                if kind == .income { draft.type = .personalIncome }
            })
    }

    var body: some View {
        Group {
            if isBeta { betaSections } else { classicSections }
        }
        .onChange(of: draft.type) { previousType, _ in
            draft.prepareForTypeChange(from: previousType, availableAccountIDs: Set(accounts.map(\.id)))
            // 按原文记账: the other direction has other categories; choose again.
            choice?.wrappedValue.category = false
            draft.remapAccount(accounts: accounts, groups: groups)
        }
        .onChange(of: draft.currency) { _, _ in draft.remapAccount(accounts: accounts, groups: groups) }
    }

    private var classicSections: some View {
        Group {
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
                TransferFormSections(draft: $exchangeDraft, groups: groups, focused: isEditing)
            } else {
                amountSection
                detailsSection
                if draft.isPersonal { paymentSection }
                accountChangeSection
            }
        }
    }

    // MARK: Sections

    private var amountSection: some View {
        Section {
            VStack(spacing: 6) {
                Text(amountTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    AmountTextField("0.00", text: $draft.amountText,
                                    prompt: missing.contains(.amount) ? Text("0.00").foregroundStyle(.red) : nil,
                                    currency: draft.currency)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 48, weight: .bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .fixedSize(horizontal: true, vertical: false)
                        .focused(isEditing)
                        .accessibilityLabel("金额（\(draft.currency)）")
                        .accessibilityIdentifier("manualAmount")
                        .disabled(!draft.isPersonal)
                    currencyMenu
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            // 3.3: a new record can take the actual charge right away too.
            if let card = chargeCard {
                chargeRow(card)
            }
        }
    }

    private var detailsSection: some View {
        Section {
            if draft.isPersonal {
                categoryPicker
            }
            DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                .accessibilityIdentifier("manualDate")
            LabeledContent("内容") {
                TextField("必填", text: $draft.description,
                          prompt: missing.contains(.description) ? Text("必填").foregroundStyle(.red) : nil)
                    .multilineTextAlignment(.trailing)
                    .focused(isEditing)
                    .accessibilityLabel("内容（必填）")
                    .accessibilityIdentifier("manualDescription")
            }
            .listRowBackground(rowBackground(missing.contains(.description)))
            LabeledContent("商家／地点") {
                TextField("可选", text: $draft.merchantOrLocation)
                    .multilineTextAlignment(.trailing)
                    .focused(isEditing)
                    .accessibilityLabel("商家／地点")
                    .accessibilityIdentifier("manualMerchant")
            }
            LabeledContent("备注") {
                TextField("可选", text: $draft.notes, axis: .vertical)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1...4)
                    .focused(isEditing)
                    .accessibilityLabel("备注")
                    .accessibilityIdentifier("manualNotes")
            }
        }
    }

    @ViewBuilder
    private var categoryPicker: some View {
        if let choice {
            // 按原文记账: "请选择" until the user picks one.
            Picker("分类", selection: Binding<TransactionCategory?>(
                get: { choice.wrappedValue.category ? draft.category : nil },
                set: { value in
                    guard let value else { return }
                    draft.category = value
                    choice.wrappedValue.category = true
                })) {
                if !choice.wrappedValue.category {
                    Text("请选择").tag(nil as TransactionCategory?)
                }
                ForEach(draft.categories, id: \.self) { category in
                    Text(category.localizedName).tag(Optional(category))
                }
            }
            .tint(missing.contains(.category) ? .red : nil)
            .listRowBackground(rowBackground(missing.contains(.category)))
            .accessibilityIdentifier("manualCategory")
        } else {
            Picker("分类", selection: $draft.category) {
                ForEach(draft.categories, id: \.self) { category in
                    Text(category.localizedName).tag(category)
                }
            }
            .accessibilityIdentifier("manualCategory")
        }
    }

    private var paymentSection: some View {
        Section {
            PaymentChipFlow(options: paymentOptions,
                            selected: choice?.wrappedValue.payment == false ? nil : draft.accountSelection,
                            showsError: missing.contains(.payment)) { option in
                isEditing.wrappedValue = false
                draft.selectPayment(option)
                choice?.wrappedValue.payment = true
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            keptAccounts
            currencyNotice
            if accountLoadFailed {
                Button("账户读取失败，轻点重试", action: reloadAccounts)
            }
        } header: {
            Text("支付方式").foregroundStyle(missing.contains(.payment) ? .red : .secondary)
        }
    }

    @ViewBuilder
    var keptAccounts: some View {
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
    }

    private var accountChangeSection: some View {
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
            // 3.3: a cross-currency charge has its own field above; the
            // same-currency movements here cannot reach that account.
            if draft.isPersonal && draft.accountSelection != .rmb && chargeCard == nil {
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
                if draft.isPersonal && !draft.usesCustomMovements && chargeCard == nil {
                    Text("默认与金额相同")
                }
            }
        } footer: {
            Text(financialHelp)
        }
    }

    /// 05c: a 1 pt red outline on a row still to fill.
    private func rowBackground(_ isMissing: Bool) -> some View {
        Rectangle()
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay { if isMissing { Rectangle().strokeBorder(.red, lineWidth: 1) } }
    }

    // MARK: Pieces

    private var amountTitle: String {
        switch draft.type {
        case .personalExpense: chargeCard == nil ? String(localized: "实际个人支出") : String(localized: "实际个人支出（消费币种）")
        case .personalIncome: chargeCard == nil ? String(localized: "实际个人收入") : String(localized: "实际个人收入（消费币种）")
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

    var chargeCard: (group: AccountGroupSnapshot, currency: String)? { draft.chargeCard(in: groups) }

    /// Design 08: "实际扣款" under the amount, in the card's primary currency.
    /// Empty shows a red "未补充"; saving empty keeps the record 待补充.
    private func chargeRow(_ card: (group: AccountGroupSnapshot, currency: String)) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("实际扣款")
                // 3.2: a transport card or "other" account has one currency, not a 主币种.
                Text(verbatim: card.group.type.hasPrimaryCurrency
                     ? String(localized: "\(card.group.name) · 主币种 \(card.currency)")
                     : "\(card.group.name) · \(card.currency)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(card.currency).foregroundStyle(.secondary)
            AmountTextField("", text: $draft.actualChargeText,
                            prompt: Text("未补充").foregroundStyle(.red), currency: card.currency)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold)).monospacedDigit()
                .frame(maxWidth: 130)
                .focused(isEditing)
                .accessibilityLabel("实际扣款（\(card.currency)）")
                .accessibilityIdentifier("manualActualCharge")
        }
    }

    @ViewBuilder
    var currencyNotice: some View {
        if transactionID == nil, let card = chargeCard {
            Text("\(card.group.name)里没有 \(draft.currency)，请在上方填写实际扣了多少\(CurrencyTable.localizedName(card.currency))。暂时不知道可以先空着，这笔会放进「待补充」，之后再填。")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("manualCurrencyNotice")
        }
        if !isBeta, draft.isPersonal, draft.hasOutsideCurrency, chargeCard == nil {
            Text("App 的账户里没有 \(draft.currency)，请选实际扣款的账户（不能是现金或未指定）。实际扣了多少可以之后再补。")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("manualCurrencyNotice")
        } else if let group = draft.accountLackingCurrency(in: groups) {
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
                    openExchange(exchange)
                }
                .accessibilityIdentifier("manualGoExchange")
            }
        }
    }

    /// Chip options mirror the former payment picker exactly; the accessibility
    /// label keeps the account type so similarly named accounts stay distinct.
    var paymentOptions: [PaymentChipOption] {
        var options: [PaymentChipOption] = []
        if draft.originalSourceAccountID != nil || draft.originalDestinationAccountID != nil
            || draft.originalFinancials?.movements.isEmpty == false || draft.preservesIndependentMovements {
            options.append(.init(selection: .keepExisting, title: String(localized: "保留现有账户"), label: String(localized: "保留现有账户")))
        }
        options += groups.map {
            .init(selection: draft.paymentSelection(for: $0), title: $0.name,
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

    func accountName(_ id: UUID) -> String {
        accountNames[id] ?? String(localized: "原账户已不可用（保留关联）")
    }

    var financialHelp: String {
        switch draft.type {
        case .personalExpense, .personalIncome:
            // 3.3: a cross-currency charge has no "same amount" or custom option.
            if chargeCard != nil {
                return String(localized: "金额为实际个人收支，币种在金额右边选。账户里没有这个币种，账户变化按上方的实际扣款计算。不做任何换算。")
            }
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
    var movementFields: some View {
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
                currency: draft.currency, isEditing: isEditing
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
        // 3.3: preview the charge in the account's own currency, as saving does.
        let chargeCurrency = chargeCard?.currency
        let result = Result {
            var preview = draft
            preview.chargeCurrency = chargeCurrency
            return try preview.financialPreview(accountIDs: Set(accounts.map(\.id)))
        }
        switch result {
        case let .success(.some(values)):
            LabeledContent("实际个人收支") {
                Text(Money.displaySigned(values.actualAmountCents, currency: draft.currency)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("manualActualPreview")
            if values.movements.isEmpty {
                // 3.3: an empty 实际扣款 is not "no change"; it is still to fill.
                Text(values.crossCurrencyAccountID == nil ? "无账户变化" : "实际扣款未填，保存后放进「待补充」")
                    .foregroundStyle(.secondary)
            } else if !draft.usesCustomMovements {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    LabeledContent(accountName(movement.accountID)) {
                        // 3.3: the actual charge is in that account's own currency.
                        Text(AmountStyle.compact(movement.deltaCents,
                                                 currency: movement.accountID == values.crossCurrencyAccountID
                                                     ? (chargeCurrency ?? draft.currency) : draft.currency))
                            .monospacedDigit()
                    }
                }
            }
        case .success(nil):
            Text("原账户影响尚未确定，保留原记录并等待复核。")
                .font(.footnote).foregroundStyle(.secondary)
        case let .failure(error):
            // 3.3: no amount error before an amount has been typed.
            if !draft.isPersonal || !draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(error.localizedDescription)
                    .font(.footnote).foregroundStyle(.secondary)
            }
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

/// A wrapping row of capsule choices for the payment method. `selected` nil:
/// nothing chosen yet (3.1 按原文记账); `showsError` outlines every chip red.
private struct PaymentChipFlow: View {
    let options: [PaymentChipOption]
    let selected: ManualAccountSelection?
    var showsError = false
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
                        .overlay { if showsError { Capsule().strokeBorder(.red, lineWidth: 1) } }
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
