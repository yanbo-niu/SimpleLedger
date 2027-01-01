import SwiftData
import SwiftUI

/// 3.0 design 04: a per-currency balance summary, then one card per account
/// with a row per currency. Currencies never add up; zero lines are hidden.
struct AccountsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var loadFailed = false
    @State private var editing: AccountGroupSnapshot?
    @State private var adding = false
    @State private var calculation: FinancialCalculation?
    @State private var financialError: String?
    @State private var adjusting: AccountSnapshot?
    @State private var lastSync: Date?
    @State private var syncedCalculation: FinancialCalculation?
    @State private var confirmingSync = false
    @State private var foreignPending = 0
    @State private var cardPending: [UUID: Int] = [:]
    @Environment(\.isBeta) private var isBeta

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
            } else if groups.isEmpty {
                ContentUnavailableView("暂无账户", systemImage: "creditcard",
                    description: Text("添加银行卡、现金或交通卡，记录初始余额。"))
            } else if isBeta {
                betaList
            } else {
                List {
                    summaryCard
                    Section { ForeignActivityEntryRow(pendingCount: foreignPending) }
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        Section {
                            accountHeader(group)
                            ForEach(visibleLines(group)) { line in
                                lineRow(line, in: group)
                            }
                            if let count = cardPending[group.id], count > 0 {
                                // Design 04: "N 笔待补充 ›" under the card; no badge or colour.
                                NavigationLink { ForeignActivityView() } label: {
                                    Text("\(count) 笔待补充").font(.subheadline).foregroundStyle(.secondary)
                                        .padding(.leading, 44)
                                }
                                .accessibilityIdentifier("accountPending-\(group.id)")
                            }
                            if visibleLines(group).isEmpty {
                                Button { editing = group } label: {
                                    Label("添加币种", systemImage: "plus.circle.fill")
                                }
                                .accessibilityIdentifier("accountAddCurrencyEntry-\(group.id)")
                            }
                        } header: {
                            if index == 0 { Text(String(localized: "page.accounts", defaultValue: "账户")) }
                        } footer: {
                            if index == groups.count - 1 { footer }
                        }
                    }
                }
                .accessibilityIdentifier("accountList")
            }
        }
        .navigationTitle(String(localized: "page.accounts", defaultValue: "账户"))
        .pageTitleMode()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("添加账户", systemImage: "plus") }
                    .tint(isBeta ? ChatStyle.text : .primary)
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
            Text("将以当前时间作为所有账户的同步时间，同步后“比上次同步”归零，不会修改或删除任何交易。")
        }
        .sheet(isPresented: $adding, onDismiss: load) { AccountEditorView() }
        .sheet(item: $editing, onDismiss: load) { group in AccountEditorView(group: group) }
        .sheet(item: $adjusting, onDismiss: load) { line in BalanceAdjustmentView(account: line) }
    }

    // MARK: - Beta 版

    /// Cards on the page itself; the swipe on a currency stays.
    private var betaList: some View {
        List {
            Section {
                AccountsBetaSummary(totals: currencyTotals,
                                    nextSync: lastSync.map { BalanceSyncSchedule.dayText(BalanceSyncSchedule.nextAutoSync(after: $0)) },
                                    sync: { confirmingSync = true })
                    .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                ForeignActivityEntryRow(pendingCount: foreignPending)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparatorTint(ChatStyle.line)
            ForEach(groups) { group in
                Section { betaCard(group) } footer: {
                    if group.id == groups.last?.id { footer }
                }
                .listRowBackground(group.type.betaCard)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .background(ChatStyle.background)
        .accessibilityIdentifier("accountList")
    }

    @ViewBuilder
    private func betaCard(_ group: AccountGroupSnapshot) -> some View {
        Button { editing = group } label: { AccountBetaHeader(group: group) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(groupAccessibilityText(group))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("accountRow-\(group.id)")
            .accessibilityHint("编辑账户名称、类型、币种或初始余额")
        let lines = visibleLines(group)
        ForEach(lines) { line in
            AccountBetaLine(currency: line.currency,
                            balance: calculation?.balances[line.id].map { Money.grouped($0, currency: line.currency) }
                                ?? String(localized: "暂不可用"),
                            type: group.type, isFirst: line.id == lines.first?.id)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("accountLine-\(line.id)")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) { adjustButton(line, in: group) }
        }
        if let count = cardPending[group.id], count > 0 {
            NavigationLink { AwaitingChargesView() } label: {
                Text("\(count) 笔待补充").chatFont(15).foregroundStyle(group.type.betaNote)
            }
            .accessibilityIdentifier("accountPending-\(group.id)")
        }
        if lines.isEmpty {
            Button("添加币种") { editing = group }
                .foregroundStyle(ChatStyle.link)
                .accessibilityIdentifier("accountAddCurrencyEntry-\(group.id)")
        }
    }

    // MARK: - Summary

    private var summaryCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("当前余额合计")
                    Spacer()
                    Text("比上次同步")
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if let totals = currencyTotals {
                    if totals.isEmpty {
                        Text("NA").font(.title.bold()).foregroundStyle(.secondary)
                            .accessibilityIdentifier("accountCurrentTotal")
                    } else {
                        ForEach(totals, id: \.currency) { total in
                            HStack(alignment: .firstTextBaseline) {
                                MoneyText(cents: total.current, currency: total.currency,
                                          font: .system(size: 28, weight: .bold), codeFont: .subheadline.weight(.semibold))
                                    .accessibilityIdentifier("accountCurrentTotal-\(total.currency)")
                                Spacer(minLength: 8)
                                Text(total.change.map { Money.unsignedGrouped($0, currency: total.currency) } ?? "")
                                    .font(.body).monospacedDigit()
                                    .foregroundStyle(changeColor(total.change ?? 0))
                                    .accessibilityLabel(total.changeText)
                                    .accessibilityIdentifier("accountSyncChange-\(total.currency)")
                            }
                        }
                    }
                } else {
                    Text("暂不可用").font(.title2.bold()).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 8) {
                    if let lastSync {
                        Text("下次自动同步 \(BalanceSyncSchedule.dayText(BalanceSyncSchedule.nextAutoSync(after: lastSync)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("accountNextAutoSync")
                    }
                    Spacer(minLength: 8)
                    Button { confirmingSync = true } label: {
                        Text("同步").font(.body.weight(.semibold))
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

    struct CurrencyTotal {
        let currency: String
        let current: Int64
        /// nil when the synced figure cannot be calculated.
        let change: Int64?

        /// For VoiceOver.
        var changeText: String {
            guard let change else { return String(localized: "比上次同步暂不可用") }
            let amount = Money.display(change < 0 ? -change : change, currency: currency)
            if change < 0 { return String(localized: "比上次同步减少 \(amount)") }
            return change > 0 ? String(localized: "比上次同步增加 \(amount)") : String(localized: "与上次同步持平")
        }
    }

    /// Per-currency totals over lines not deleted; zero totals are hidden.
    /// nil when the ledger cannot be calculated.
    private var currencyTotals: [CurrencyTotal]? {
        guard let calculation else { return nil }
        let lines = groups.flatMap(\.lines)
        let codes = Set(lines.map(\.currency)).sorted { CurrencyTable.order($0) < CurrencyTable.order($1) }
        var result: [CurrencyTotal] = []
        for code in codes {
            let ids = lines.filter { $0.currency == code }.map(\.id)
            guard let current = try? FinancialEngine.checkedSum(ids.compactMap { calculation.balances[$0] }),
                  current != 0 else { continue }
            let synced = syncedCalculation.flatMap { synced in
                try? FinancialEngine.checkedSum(ids.compactMap { synced.balances[$0] })
            }
            let change = synced.flatMap { try? BalanceSyncSummary.make(synced: [$0], current: [current]).changeCents }
            result.append(CurrencyTotal(currency: code, current: current, change: change))
        }
        return result
    }

    private func changeColor(_ change: Int64) -> Color {
        change < 0 ? .red : (change > 0 ? .green : .secondary)
    }

    // MARK: - Account cards

    private func accountHeader(_ group: AccountGroupSnapshot) -> some View {
        Button { editing = group } label: {
            HStack(spacing: 12) {
                AccountIcon(type: group.type, size: 32)
                Text(verbatim: group.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let primary = group.primaryCurrency {
                    Text("主币种 \(primary)").font(.footnote).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(groupAccessibilityText(group))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("accountRow-\(group.id)")
        .accessibilityHint("编辑账户名称、类型、币种或初始余额")
    }

    private func lineRow(_ line: AccountLineSnapshot, in group: AccountGroupSnapshot) -> some View {
        HStack {
            Text("\(CurrencyTable.localizedName(line.currency)) \(Text(verbatim: line.currency).font(.footnote).foregroundStyle(.secondary))")
            Spacer(minLength: 8)
            Text(calculation?.balances[line.id].map { Money.grouped($0, currency: line.currency) } ?? String(localized: "暂不可用"))
                .font(.body.weight(.semibold)).monospacedDigit()
        }
        .padding(.leading, 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("accountLine-\(line.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            adjustButton(line, in: group)
        }
    }

    @ViewBuilder
    private func adjustButton(_ line: AccountLineSnapshot, in group: AccountGroupSnapshot) -> some View {
        if let entry = entryLine(line, in: group) {
            Button { adjusting = entry } label: {
                Label("调整余额", systemImage: "arrow.left.arrow.right")
            }
            .tint(.orange)
            .accessibilityIdentifier("accountAdjust-\(line.id)")
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("各币种分开计算，不相加。左滑一个币种可调整余额。")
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

    /// Lines with a non-zero balance. A bank card or a single-currency
    /// account whose lines are all zero still shows its first line, so the
    /// card never looks unfinished.
    private func visibleLines(_ group: AccountGroupSnapshot) -> [AccountLineSnapshot] {
        guard let calculation else { return group.lines }
        let nonZero = group.lines.filter { (calculation.balances[$0.id] ?? 0) != 0 }
        if nonZero.isEmpty, group.type.hasPrimaryCurrency || group.type.isSingleCurrency,
           let primary = group.lines.first { return [primary] }
        return nonZero
    }

    /// Balance adjustments are recorded per currency line.
    private func entryLine(_ line: AccountLineSnapshot, in group: AccountGroupSnapshot) -> AccountSnapshot? {
        AccountSnapshot(id: line.id, groupID: group.id, name: group.name, type: group.type,
                               aliases: group.aliases, currency: line.currency)
    }

    /// VoiceOver reads every currency's balance in full.
    private func groupAccessibilityText(_ group: AccountGroupSnapshot) -> String {
        var parts = [group.name, group.type.localizedName]
        if let primary = group.primaryCurrency { parts.append(String(localized: "主币种 \(primary)")) }
        for line in group.lines {
            if let balance = calculation?.balances[line.id] {
                parts.append(String(localized: "\(CurrencyTable.localizedName(line.currency))余额 \(Money.display(balance, currency: line.currency))"))
            }
        }
        return parts.joined(separator: AppText.comma)
    }

    private func load() {
        do {
            groups = try AccountStore.groups(in: modelContext.container)
            foreignPending = ForeignActivityReader.pendingCount(in: modelContext.container, exchangesOnly: isBeta)
            cardPending = ForeignActivityReader.pendingCardSpends(in: modelContext.container)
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
