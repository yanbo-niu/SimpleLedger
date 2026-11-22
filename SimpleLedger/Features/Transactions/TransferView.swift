import SwiftData
import SwiftUI

/// 3.0 design 06: 兑换／转账 sheet. "从" and "到" cards, each with an account
/// capsule, a large amount and a currency capsule; then date and notes. No
/// category, income or expense wording, no rate and no fee field.
struct TransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: ExchangeDraft
    @State private var saver = ExchangeSaver()
    @State private var editor = TransactionEditor()
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var errorMessage: String?
    @State private var confirmsDelete = false
    @FocusState private var focused: Bool

    let transactionID: UUID?
    let onSaved: () -> Void

    init(transactionID: UUID? = nil, draft: ExchangeDraft = ExchangeDraft(), onSaved: @escaping () -> Void = {}) {
        self.transactionID = transactionID
        _draft = State(initialValue: draft)
        self.onSaved = onSaved
    }

    private var busy: Bool { saver.isSaving || saver.isCompleted || editor.isSaving || editor.isCompleted }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 6) {
                        endCard(title: "从", end: draft.from, isFrom: true)
                        Image(systemName: "arrow.down")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular, in: Circle())
                            .accessibilityHidden(true)
                        endCard(title: "到", end: draft.to, isFrom: false)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                        .accessibilityIdentifier("transferDate")
                    LabeledContent("备注") {
                        TextField("可选，比如：机场 ATM 取现", text: $draft.notes)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityIdentifier("transferNotes")
                    }
                } footer: {
                    Text(draft.hasAnyAmount && (draft.from.amountText.isEmpty || draft.to.amountText.isEmpty)
                         ? "不算收入，也不算支出。两边金额都手填，不换算。空着的一边保存后进「待补充」，等银行扣款出来再填。"
                         : "不算收入，也不算支出。两边金额都手填，不换算。")
                }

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
                    Button("取消") { dismiss() }.disabled(busy).accessibilityIdentifier("transferCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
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
            .confirmationDialog("删除这笔兑换／转账？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive, action: delete)
                    .accessibilityIdentifier("transferConfirmDelete")
            } message: { Text("删除后两个账户的余额都会退回。") }
            .onAppear(perform: load)
        }
        .interactiveDismissDisabled(busy)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
    }

    private func amountBinding(isFrom: Bool) -> Binding<String> {
        Binding(get: { isFrom ? draft.from.amountText : draft.to.amountText },
                set: { isFrom ? draft.setFromAmount($0) : draft.setToAmount($0) })
    }

    private func endCard(title: String, end: ExchangeEnd, isFrom: Bool) -> some View {
        let key = isFrom ? "From" : "To"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(groups) { group in
                        Button(group.name) { selectAccount(group, isFrom: isFrom) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(groups.first { $0.id == end.groupID }?.name ?? "选择账户")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.fill.tertiary, in: Capsule())
                }
                .accessibilityIdentifier("transfer\(key)Account")
            }
            HStack {
                AmountTextField("可先留空", text: amountBinding(isFrom: isFrom), currency: end.currency)
                    .font(.system(size: 40, weight: .bold)).monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .focused($focused)
                    .accessibilityLabel("\(title)的金额")
                    .accessibilityIdentifier("transfer\(key)Amount")
                Menu {
                    ForEach(currencyChoices(isFrom: isFrom), id: \.self) { code in
                        Button("\(CurrencyTable.name(code)) \(code)") {
                            isFrom ? draft.setFromCurrency(code) : draft.setToCurrency(code)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(end.currency).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                }
                .accessibilityLabel("\(title)的币种 \(end.currency)")
                .accessibilityIdentifier("transfer\(key)Currency")
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// "从" offers the currencies the account holds; "到" offers every
    /// currency (a cash account gains a new line automatically).
    private func currencyChoices(isFrom: Bool) -> [String] {
        let end = isFrom ? draft.from : draft.to
        guard isFrom, let group = groups.first(where: { $0.id == end.groupID }) else {
            return CurrencyTable.all.map(\.code)
        }
        return group.lines.map(\.currency)
    }

    private func selectAccount(_ group: AccountGroupSnapshot, isFrom: Bool) {
        if isFrom {
            draft.from.groupID = group.id
            if !group.lines.contains(where: { $0.currency == draft.from.currency }),
               let first = group.primaryCurrency ?? group.lines.first?.currency {
                draft.setFromCurrency(first)
            }
        } else {
            draft.to.groupID = group.id
        }
    }

    private func load() {
        groups = (try? AccountStore.groups(in: modelContext.container)) ?? []
    }

    private func save() {
        focused = false
        do {
            guard try saver.save(draft, id: transactionID, in: modelContext.container) != nil else { return }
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
