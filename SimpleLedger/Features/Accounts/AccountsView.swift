import SwiftData
import SwiftUI

struct AccountsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var accounts: [AccountSnapshot] = []
    @State private var loadFailed = false
    @State private var editing: AccountSnapshot?
    @State private var adding = false
    @State private var calculation: FinancialCalculation?
    @State private var financialError: String?
    @State private var adjusting: AccountSnapshot?

    var body: some View {
        Group {
            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取账户", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的账户。")
                } actions: {
                    Button("重试", action: load)
                }
            } else if accounts.isEmpty {
                ContentUnavailableView("还没有 SGD 账户", systemImage: "creditcard",
                    description: Text("添加银行卡、现金或交通卡，记录初始余额。"))
            } else {
                List {
                    Section {
                        ForEach(accounts) { account in
                            Button {
                                editing = account
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: account.draft.name)
                                        .font(.body)
                                    Text(account.draft.type.displayName)
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("初始余额 SGD \(account.draft.initialBalanceText)")
                                        .font(.subheadline).monospacedDigit()
                                    if let balance = calculation?.balances[account.id] {
                                        Text("当前余额 SGD \(SGDAmount.formatted(balance))")
                                            .font(.subheadline.weight(.medium)).monospacedDigit()
                                    } else {
                                        Text("当前余额暂不可用")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("accountRow-\(account.id)")
                            .accessibilityHint("编辑账户名称、类型、别名或初始余额")
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("调整余额") { adjusting = account }
                                    .tint(.orange)
                                    .accessibilityIdentifier("accountAdjust-\(account.id)")
                            }
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("当前余额由初始余额与已确认有效账目的账户变化重新计算。")
                            Text("账户行左滑可记录余额调整，不计个人收入或支出。")
                            if let calculation, !calculation.excludedTransactionIDs.isEmpty {
                                Text("另有 \(calculation.excludedTransactionIDs.count) 笔未确认或待复核记录未计入，请在账本核对；当前余额仅反映已核实账目。")
                            }
                            if let financialError {
                                Text(financialError)
                                Button("重试核算", action: load)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("accountList")
            }
        }
        .navigationTitle("账户")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("添加账户", systemImage: "plus") }
                    .accessibilityIdentifier("accountAdd")
            }
        }
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in if phase == .active { load() } }
        .sheet(isPresented: $adding, onDismiss: load) { AccountEditorView() }
        .sheet(item: $editing, onDismiss: load) { account in
            AccountEditorView(account: account)
        }
        .sheet(item: $adjusting, onDismiss: load) { account in
            ManualTransactionView(draft: adjustmentDraft(for: account)) { }
        }
    }

    private func adjustmentDraft(for account: AccountSnapshot) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.type = .balanceAdjustment
        draft.prepareForTypeChange(from: .personalExpense, availableAccountIDs: Set(accounts.map(\.id)))
        draft.description = "\(account.draft.name)余额调整"
        draft.movementDrafts = [ManualMovementDraft(accountID: account.id, amountText: "")]
        return draft
    }

    private func load() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            loadFailed = false
            do {
                calculation = try FinancialLedgerReader.load(in: modelContext.container)
                financialError = nil
            } catch {
                calculation = nil
                financialError = error.localizedDescription
            }
        } catch { loadFailed = true }
    }
}
