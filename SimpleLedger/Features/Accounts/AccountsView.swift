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
                ContentUnavailableView("暂无 SGD 账户", systemImage: "creditcard",
                    description: Text("添加银行卡、现金或交通卡，记录初始余额。"))
            } else {
                List {
                    summaryCard
                    Section {
                        ForEach(accounts) { account in
                            Button {
                                editing = account
                            } label: {
                                HStack(spacing: 14) {
                                    AccountIcon(type: account.draft.type, size: 40)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: account.draft.name)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        if let synced = syncedCalculation?.balances[account.id] {
                                            Text("上次同步 S$" + SGDAmount.grouped(synced))
                                                .font(.subheadline).monospacedDigit()
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Text(calculation?.balances[account.id].map { "S$" + SGDAmount.grouped($0) } ?? "暂不可用")
                                        .font(.body.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(.primary)
                                }
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(rowAccessibilityText(account))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("accountRow-\(account.id)")
                            .accessibilityHint("编辑账户名称、类型、别名或初始余额")
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button { adjusting = account } label: {
                                    Label("调整余额", systemImage: "arrow.left.arrow.right")
                                }
                                .tint(.orange)
                                .accessibilityIdentifier("accountAdjust-\(account.id)")
                            }
                        }
                    } header: {
                        Text("SGD 账户")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("人民币支付和未指定账户的消费会计入支出，但不改变这里的余额。左滑账户可记录余额调整。")
                                .accessibilityIdentifier("accountFooterHelp")
                            if let calculation, !calculation.excludedTransactionIDs.isEmpty {
                                Text("另有 \(calculation.excludedTransactionIDs.count) 笔待核对的交易未计入，请在账本中处理；当前余额仅包含已入账交易。")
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
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("添加账户", systemImage: "plus") }
                    .tint(.primary)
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
            Text("将以当前时间作为所有账户的同步时间，同步后“上次同步”与“当前余额”一致，不会修改或删除任何交易。")
        }
        .sheet(isPresented: $adding, onDismiss: load) { AccountEditorView() }
        .sheet(item: $editing, onDismiss: load) { account in
            AccountEditorView(account: account, currentBalance: calculation?.balances[account.id])
        }
        .sheet(item: $adjusting, onDismiss: load) { account in
            BalanceAdjustmentView(account: account)
        }
    }

    @ViewBuilder
    private var summaryCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("当前余额合计").font(.subheadline).foregroundStyle(.secondary)
                if let summary {
                    Text("S$" + SGDAmount.grouped(summary.currentTotalCents))
                        .font(.system(size: 44, weight: .bold)).monospacedDigit()
                        .minimumScaleFactor(0.5).lineLimit(1)
                        .accessibilityIdentifier("accountCurrentTotal")
                    Text(summary.changeText)
                        .font(.body).monospacedDigit()
                        .foregroundStyle(changeColor(summary.direction))
                        .accessibilityIdentifier("accountSyncChange")
                } else {
                    Text("暂不可用").font(.title2.bold()).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 8) {
                    if let lastSync {
                        Text("上次同步 \(BalanceSyncSchedule.dayText(lastSync)) · 下次自动 \(BalanceSyncSchedule.dayText(BalanceSyncSchedule.nextAutoSync(after: lastSync)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("accountNextAutoSync")
                    }
                    Spacer(minLength: 8)
                    Button { confirmingSync = true } label: {
                        Label("同步", systemImage: "arrow.clockwise").font(.body.weight(.semibold))
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel("同步余额")
                    .accessibilityIdentifier("accountSyncBalances")
                }
            }
            .padding(.vertical, 6)
        }
    }

    /// VoiceOver keeps the full wording of both balances.
    private func rowAccessibilityText(_ account: AccountSnapshot) -> String {
        var parts = [account.draft.name, account.draft.type.displayName]
        if let lastSync, let synced = syncedCalculation?.balances[account.id] {
            parts.append("上次同步余额（\(BalanceSyncSchedule.dayText(lastSync))）SGD \(SGDAmount.formatted(synced))")
        } else {
            parts.append("上次同步余额暂不可用")
        }
        if let balance = calculation?.balances[account.id] {
            parts.append("当前余额（截至今天）SGD \(SGDAmount.formatted(balance))")
        } else {
            parts.append("当前余额暂不可用")
        }
        return parts.joined(separator: "，")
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

/// Coloured square icon per account type.
struct AccountIcon: View {
    let type: SGDAccountType
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch type {
        case .bank: "creditcard"
        case .cash: "banknote"
        case .transportCard: "tram.fill"
        case .other: "wallet.bifold"
        }
    }

    private var color: Color {
        switch type {
        case .bank: .blue
        case .cash: .green
        case .transportCard: .orange
        case .other: .indigo
        }
    }
}
