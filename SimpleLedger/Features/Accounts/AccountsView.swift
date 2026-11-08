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
    @State private var lastSync: Date?
    @State private var syncedCalculation: FinancialCalculation?
    @State private var confirmingSync = false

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
                    if let lastSync {
                        Section {
                            HStack {
                                Text("下次自动同步：\(BalanceSyncSchedule.dayText(BalanceSyncSchedule.nextAutoSync(after: lastSync)))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("accountNextAutoSync")
                                Spacer()
                                Button("同步余额") { confirmingSync = true }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("accountSyncBalances")
                            }
                        }
                    }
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
                                    if let lastSync, let synced = syncedCalculation?.balances[account.id] {
                                        Text("上次同步余额（\(BalanceSyncSchedule.dayText(lastSync))）SGD \(SGDAmount.formatted(synced))")
                                            .font(.subheadline).monospacedDigit()
                                    } else {
                                        Text("上次同步余额暂不可用")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    if let balance = calculation?.balances[account.id] {
                                        Text("当前余额（截至今天）SGD \(SGDAmount.formatted(balance))")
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
                            Text("当前余额＝初始余额＋已确认有效账目的账户变化（含余额调整）；上次同步余额只计同步时间及之前记入的账目。初始余额可在账户编辑页查看和修改。")
                            Text("同步只记录同步时间，不会修改或删除任何账目；距上次同步满 7 天自动同步一次。")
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
                    if let summary {
                        Section("汇总") {
                            LabeledContent("上次同步余额合计", value: "SGD \(SGDAmount.formatted(summary.syncedTotalCents))")
                                .monospacedDigit()
                            LabeledContent("当前余额合计", value: "SGD \(SGDAmount.formatted(summary.currentTotalCents))")
                                .monospacedDigit()
                            Text(summary.changeText)
                                .font(.body.weight(.medium)).monospacedDigit()
                                .foregroundStyle(changeColor(summary.direction))
                                .accessibilityIdentifier("accountSyncChange")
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
        .alert("同步余额？", isPresented: $confirmingSync) {
            Button("取消", role: .cancel) { }
            Button("同步") {
                BalanceSyncStore().syncNow()
                load()
            }
        } message: {
            Text("将以现在作为所有账户的同步时间，同步后两行余额相同。不会修改或删除任何账目。")
        }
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

    private var summary: BalanceSyncSummary? {
        guard let calculation, let syncedCalculation else { return nil }
        let ids = accounts.map(\.id)
        let synced = ids.compactMap { syncedCalculation.balances[$0] }
        let current = ids.compactMap { calculation.balances[$0] }
        guard synced.count == ids.count, current.count == ids.count else { return nil }
        return try? BalanceSyncSummary.make(synced: synced, current: current)
    }

    private func changeColor(_ direction: BalanceChangeDirection) -> Color {
        switch direction {
        case .decreased: .red
        case .increased: .green
        case .unchanged: .secondary
        }
    }

    private func load() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            loadFailed = false
            let syncTime = BalanceSyncStore().refresh()
            lastSync = syncTime
            do {
                calculation = try FinancialLedgerReader.load(in: modelContext.container)
                syncedCalculation = try FinancialLedgerReader.load(in: modelContext.container, recordedThrough: syncTime)
                financialError = nil
            } catch {
                calculation = nil
                syncedCalculation = nil
                financialError = error.localizedDescription
            }
        } catch { loadFailed = true }
    }
}
