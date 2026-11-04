import SwiftData
import SwiftUI

struct AccountEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: AccountDraft
    @State private var saver = AccountSaver()
    @State private var errorMessage: String?
    @State private var confirmsBalance = false
    @FocusState private var focused: Bool
    private let account: AccountSnapshot?

    init(account: AccountSnapshot? = nil) {
        self.account = account
        _draft = State(initialValue: account?.draft ?? AccountDraft())
    }

    private var busy: Bool { saver.isSaving || saver.savedID != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("账户信息") {
                    TextField("账户名称（必填）", text: $draft.name)
                        .focused($focused)
                        .accessibilityIdentifier("accountName")
                    Picker("类型", selection: $draft.type) {
                        ForEach(SGDAccountType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .accessibilityIdentifier("accountType")
                    LabeledContent("币种", value: "SGD（新加坡元）")
                }
                Section {
                    LabeledContent("初始余额（SGD）") {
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
                } header: {
                    Text("初始余额")
                } footer: {
                    Text("开始记账时的余额，可为零或负数。更正会替换初始值，不会新增交易；当前余额将据此重新计算。")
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
                    Text("例如工资卡、日常卡。改名或修改别名不会改变账户身份。")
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
                Button("知道了", role: .cancel) { errorMessage = nil }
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
