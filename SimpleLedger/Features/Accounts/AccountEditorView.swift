import SwiftData
import SwiftUI

/// 3.0 design 05: name, type chips, a fixed primary currency for bank cards
/// only, one opening balance per currency, add/remove currency lines, and
/// deleting the account. Removing a line or the account asks no confirmation
/// for a line (用户确认) and a destructive confirmation for the account.
/// A transport card or "other" account has exactly one currency, chosen like
/// a bank card's primary currency (2026-11-23).
struct AccountEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: AccountDraft
    @State private var saver = AccountSaver()
    @State private var errorMessage: String?
    @State private var confirmsBalance = false
    @State private var confirmsDelete = false
    @State private var typeMessage: String?
    @FocusState private var focused: Bool
    /// The currency line whose opening balance is being typed.
    @FocusState private var focusedLine: AccountLineDraft.ID?
    @State private var amountFrames = AmountFrames()
    private let group: AccountGroupSnapshot?

    /// Where the amounts are on screen; a class so scrolling redraws nothing.
    private final class AmountFrames { var bottom: [AccountLineDraft.ID: CGFloat] = [:] }

    init(group: AccountGroupSnapshot? = nil) {
        self.group = group
        _draft = State(initialValue: group.map { AccountDraft(group: $0) } ?? AccountDraft())
    }

    private var busy: Bool { saver.isSaving || saver.savedID != nil }

    /// 3.0: cash accounts may leave the name empty; it saves as "现金".
    private var namePrompt: String { draft.type == .cash ? SGDAccountType.cash.localizedName : String(localized: "账户名称（必填）") }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            Form {
                Section {
                    VStack(spacing: 14) {
                        AccountIcon(type: draft.type, size: 64)
                        TextField(namePrompt, text: $draft.name)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 12)
                            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .focused($focused)
                            .accessibilityLabel(draft.type == .cash ? "账户名称（选填）" : "账户名称（必填）")
                            .accessibilityIdentifier("accountName")
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Section("类型") {
                    typeChips
                }
                .listRowBackground(Color.clear)

                if draft.showsPrimary {
                    Section {
                        primaryRow
                    } header: {
                        // 3.3: a transport card or "other" account has one currency, not a 主币种.
                        Text(primaryTitle)
                    } footer: {
                        Text(draft.type.hasPrimaryCurrency
                             ? "建好后不能改，选错了请删除账户重建。这张卡记外币时，实际扣款用主币种填。"
                             : "“\(draft.type.localizedName)”类账户只有这一个币种。建好后不能改，选错了请删除账户重建。")
                    }
                }

                Section {
                    ForEach(draft.lines) { line in
                        lineRow(line)
                    }
                    if !draft.availableCurrencies.isEmpty {
                        Menu {
                            ForEach(draft.availableCurrencies) { currency in
                                Button("\(currency.localizedName) \(currency.code)") { draft.addLine(currency.code) }
                            }
                        } label: {
                            // The whole row opens the menu, not just the text.
                            Label("添加币种", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("accountAddCurrency")
                    }
                } header: {
                    HStack {
                        Text("余额")
                        Spacer()
                        Text("初始余额")
                    }
                } footer: {
                    if !draft.type.isSingleCurrency {
                        Text(draft.type.hasPrimaryCurrency
                             ? "主币种这一行不能删除。新添加的币种初始余额为 0，左滑可直接删除。"
                             : "至少保留一个币种，余额可以为 0。新添加的币种初始余额为 0，左滑可直接删除。")
                    }
                }

                Section {
                    ForEach(draft.aliases.indices, id: \.self) { index in
                        HStack {
                            TextField("别名（选填）", text: Binding(
                                get: { draft.aliases.indices.contains(index) ? draft.aliases[index] : "" },
                                set: { value in
                                    if draft.aliases.indices.contains(index) { draft.aliases[index] = value }
                                }
                            ), axis: .vertical)
                                .focused($focused)
                                .accessibilityIdentifier("accountAlias\(index)")
                            Button {
                                if draft.aliases.indices.contains(index) { draft.aliases.remove(at: index) }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("移除别名 \(index + 1)")
                        }
                    }
                    Button("添加别名") { draft.aliases.append("") }
                        .accessibilityIdentifier("accountAliasAdd")
                } header: {
                    Text("别名（选填）")
                } footer: {
                    Text("例如工资卡、日常卡。修改名称或别名不影响该账户的历史交易。")
                }

                if group != nil {
                    Section {
                        Button("删除账户", role: .destructive) { focused = false; confirmsDelete = true }
                            .accessibilityIdentifier("accountDelete")
                    } footer: {
                        Text("删除后，账户里各币种的余额不再计入，也不能恢复；以前的交易仍会保留并显示账户名。")
                    }
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            // Room for the keyboard's floating 完成, which the system does not
            // count as part of the keyboard. Usually the system then keeps the
            // amount clear of it by itself; if not, scroll once more.
            .safeAreaPadding(.bottom, 72)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { note in
                guard let focusedLine, let bottom = amountFrames.bottom[focusedLine],
                      let keyboard = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                      bottom > keyboard.minY - 48 else { return }
                withAnimation { scroller.scrollTo(focusedLine, anchor: .bottom) }
            }
            }
            .navigationTitle(group == nil ? "新建账户" : "编辑账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(busy).accessibilityIdentifier("accountCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: prepareSave)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .disabled(busy).accessibilityIdentifier("accountSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focused = false }
                }
            }
            .alert("无法保存账户", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? String(localized: "请检查输入后重试。")) }
            .alert("无法切换类型", isPresented: Binding(
                get: { typeMessage != nil },
                set: { if !$0 { typeMessage = nil } }
            )) {
                Button("好", role: .cancel) { typeMessage = nil }
            } message: { Text(typeMessage ?? "") }
            .alert("更正初始余额？", isPresented: $confirmsBalance) {
                Button("继续编辑", role: .cancel) { }
                Button("确认更正", action: save)
                    .accessibilityIdentifier("accountConfirmBalance")
            } message: {
                Text("\(balanceChangeText)这会替换起始金额，不是当前余额调整，也不会新增交易。")
            }
            .confirmationDialog("删除“\(group?.name ?? draft.name)”？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除账户", role: .destructive, action: deleteAccount)
                    .accessibilityIdentifier("accountConfirmDelete")
            } message: {
                Text("账户余额将不再计入，也不能恢复；以前的交易会保留。")
            }
        }
        .interactiveDismissDisabled(busy)
        // Current balances decide whether extra lines may go when switching
        // to a single-currency type; unknown balances refuse the switch.
        .task {
            guard group != nil else { return }
            draft.setLedgerBalances(try? FinancialLedgerReader.load(in: modelContext.container).balances)
        }
    }

    private var typeChips: some View {
        HStack(spacing: 8) {
            ForEach(SGDAccountType.allCases, id: \.self) { type in
                let selected = draft.type == type
                Button {
                    do { try draft.setType(type) } catch { typeMessage = error.localizedDescription }
                } label: {
                    Text(type.localizedName)
                        .font(.body.weight(selected ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Color.blue : Color(.secondarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("accountType-\(type.rawValue)")
            }
        }
        .listRowInsets(EdgeInsets())
    }

    private var primaryTitle: String {
        draft.type.hasPrimaryCurrency ? String(localized: "主币种") : String(localized: "币种")
    }

    @ViewBuilder
    private var primaryRow: some View {
        let label = "\(CurrencyTable.localizedName(draft.primaryCurrency)) \(draft.primaryCurrency)"
        if draft.canPickPrimary {
            Picker(primaryTitle, selection: Binding(get: { draft.primaryCurrency }, set: { draft.setPrimary($0) })) {
                ForEach(CurrencyTable.all) { currency in
                    Text("\(currency.localizedName) \(currency.code)").tag(currency.code)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("accountPrimaryCurrency")
        } else {
            LabeledContent(primaryTitle, value: label)
                .accessibilityIdentifier("accountPrimaryCurrency")
        }
    }

    private func balanceBinding(_ line: AccountLineDraft) -> Binding<String> {
        Binding(get: { draft.lines.first { $0.id == line.id }?.initialBalanceText ?? "" },
                set: { draft.setBalanceText($0, for: line.id) })
    }

    private func lineRow(_ line: AccountLineDraft) -> some View {
        HStack(spacing: 6) {
            Text("\(CurrencyTable.localizedName(line.currency)) \(Text(verbatim: line.currency).font(.footnote).foregroundStyle(.secondary))")
            if draft.type.hasPrimaryCurrency, draft.isPrimaryLine(line) {
                Text(String(localized: "badge.primary", defaultValue: "主币种")).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer(minLength: 8)
            // Existing negative opening amounts (2.x) keep their sign.
            AmountTextField("0.00", text: balanceBinding(line), currency: line.currency, allowsSign: true)
                .multilineTextAlignment(.trailing)
                .font(.body.weight(.semibold)).monospacedDigit()
                .focused($focused)
                .focused($focusedLine, equals: line.id)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { amountFrames.bottom[line.id] = $0 }
                .accessibilityLabel("\(CurrencyTable.localizedName(line.currency))初始余额")
                .accessibilityIdentifier(line.id == draft.lines.first?.id
                                         ? "accountInitialBalance" : "accountInitialBalance-\(line.currency)")
        }
        // An explicit row background keeps the swiped row the same colour as
        // the other rows instead of the system's grey highlight.
        .listRowBackground(Color(.secondarySystemGroupedBackground))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !draft.type.isSingleCurrency && !draft.isPrimaryLine(line) && draft.lines.count > 1 {
                // The app-wide `.tint(.blue)` would otherwise paint the
                // destructive role blue; restore the system red.
                Button(role: .destructive) { draft.removeLine(line.id) } label: { Label("删除", systemImage: "trash") }
                    .tint(.red)
                    .accessibilityIdentifier("accountRemoveCurrency-\(line.currency)")
            }
        }
    }

    /// Existing lines whose opening amount changes.
    private var changedBalances: [(AccountLineDraft, Int64)] {
        guard let group else { return [] }
        return draft.lines.compactMap { line in
            guard let old = group.lines.first(where: { $0.id == line.id }),
                  let new = try? Money.cents(from: line.initialBalanceText, allowsSign: true,
                                             decimals: CurrencyTable.decimals(line.currency),
                                             invalid: AccountError.invalidBalance,
                                             outOfRange: AccountError.balanceOutOfRange),
                  new != old.initialBalanceCents else { return nil }
            return (line, old.initialBalanceCents)
        }
    }

    private var balanceChangeText: String {
        changedBalances.map { line, old in
            String(localized: "\(line.currency) 初始余额将从 \(Money.grouped(old, currency: line.currency)) 更正为 \(line.initialBalanceText)。")
        }.joined()
    }

    private func prepareSave() {
        focused = false
        do {
            _ = try draft.validatedBalances()
            if !changedBalances.isEmpty { confirmsBalance = true } else { save() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        do {
            if try saver.save(draft, groupID: group?.id, in: modelContext.container) != nil { dismiss() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func deleteAccount() {
        guard let group else { return }
        do {
            try saver.delete(groupID: group.id, in: modelContext.container)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
