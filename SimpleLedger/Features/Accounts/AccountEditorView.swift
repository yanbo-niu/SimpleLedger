import SwiftData
import SwiftUI

struct AccountEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: AccountDraft
    @State private var saver = AccountSaver()
    @State private var errorMessage: String?
    @State private var confirmsBalance = false
    @State private var adjusting = false
    @FocusState private var focused: Bool
    private let account: AccountSnapshot?
    private let currentBalance: Int64?

    init(account: AccountSnapshot? = nil, currentBalance: Int64? = nil) {
        self.account = account
        self.currentBalance = currentBalance
        _draft = State(initialValue: account?.draft ?? AccountDraft())
    }

    private var busy: Bool { saver.isSaving || saver.savedID != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        AccountIcon(type: draft.type, size: 64)
                        if account != nil {
                            Text("当前余额").font(.subheadline).foregroundStyle(.secondary)
                            Text(currentBalance.map { "S$" + SGDAmount.grouped($0) } ?? "暂不可用")
                                .font(.system(size: 40, weight: .bold)).monospacedDigit()
                                .minimumScaleFactor(0.5).lineLimit(1)
                                .accessibilityIdentifier("accountEditorBalance")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Section {
                    LabeledContent("名称") {
                        TextField("必填", text: $draft.name)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityLabel("账户名称（必填）")
                            .accessibilityIdentifier("accountName")
                    }
                    Picker("类型", selection: $draft.type) {
                        ForEach(SGDAccountType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .accessibilityIdentifier("accountType")
                    LabeledContent("初始余额") {
                        TextField("0.00", text: $draft.initialBalanceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityIdentifier("accountInitialBalance")
                    }
                    Toggle("负余额", isOn: Binding(
                        get: {
                            draft.initialBalanceText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-")
                        },
                        set: { negative in
                            var amount = draft.initialBalanceText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if amount.hasPrefix("-") || amount.hasPrefix("+") { amount.removeFirst() }
                            draft.initialBalanceText = (negative ? "-" : "") + amount
                        }
                    ))
                    .accessibilityIdentifier("accountNegative")
                } footer: {
                    Text("币种为 SGD。修改名称不影响历史交易；修改初始余额将重新计算当前余额，不会新增交易。")
                }

                if let account {
                    Section {
                        Button { focused = false; adjusting = true } label: {
                            Label("记录一次余额调整", systemImage: "arrow.left.arrow.right")
                        }
                        .accessibilityIdentifier("accountEditorAdjust")
                    } header: {
                        Text("余额与实际不符？")
                    } footer: {
                        Text("输入银行 App 中显示的实际余额，简记将自动记录差额调整，不计入个人收支。")
                    }
                    .sheet(isPresented: $adjusting) { BalanceAdjustmentView(account: account) }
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
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(account == nil ? "添加账户" : "编辑账户")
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
            } message: { Text(errorMessage ?? "请检查输入后重试。") }
            .alert("更正初始余额？", isPresented: $confirmsBalance) {
                Button("继续编辑", role: .cancel) { }
                Button("确认更正", action: save)
                    .accessibilityIdentifier("accountConfirmBalance")
            } message: {
                Text("初始余额将从 SGD \(account?.draft.initialBalanceText ?? "0.00") 更正为 SGD \(draft.initialBalanceText)。这会替换起始金额，不是当前余额调整，也不会新增交易。")
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func prepareSave() {
        focused = false
        do {
            let balance = try draft.validatedBalance()
            if let account, balance != (try account.draft.validatedBalance()) {
                confirmsBalance = true
            } else { save() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        do {
            if try saver.save(draft, id: account?.id, in: modelContext.container) != nil { dismiss() }
        } catch { errorMessage = error.localizedDescription }
    }
}
