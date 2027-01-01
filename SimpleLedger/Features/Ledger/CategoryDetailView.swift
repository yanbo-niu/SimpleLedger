import SwiftData
import SwiftUI

struct CategoryDetailView: View {
    let route: CategoryRoute
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isBeta) private var isBeta
    @State private var range: LedgerRange
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var records: [LedgerTransaction] = []
    // Keeps the fetched models' context alive while they are displayed.
    @State private var readContext: ModelContext?
    @State private var totalCents: Int64 = 0
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountCurrencies: [UUID: String] = [:]
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var detailID: UUID?
    /// A 待补充 purchase that was tapped (the chat interface).
    @State private var fillingID: UUID?
    @State private var showsManualEntry = false

    init(route: CategoryRoute) {
        self.route = route
        _range = State(initialValue: route.range)
        _startDate = State(initialValue: route.startDate)
        _endDate = State(initialValue: route.endDate)
    }

    private var interval: DateInterval? {
        if range == .custom {
            return try? FinancialSummaryCalendar.customInterval(startDate: startDate, endDate: endDate)
        }
        return range.interval(relativeTo: LedgerClock.now)
    }

    var body: some View {
        PageList {
            if isBeta {
                betaHeader
            } else {
                Section {
                    header
                        .listRowBackground(Color.clear)
                }
            }

            if range == .custom {
                Section {
                    DatePicker("开始", selection: $startDate, displayedComponents: .date)
                        .accessibilityIdentifier("categoryStartDate")
                    DatePicker("结束", selection: $endDate, displayedComponents: .date)
                        .accessibilityIdentifier("categoryEndDate")
                } footer: {
                    Text("包含开始和结束日期当天。")
                }
            }

            if loadFailed {
                Section {
                    ContentUnavailableView {
                        Label("无法读取该分类", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("请重试读取本机保存的记录。")
                    } actions: {
                        Button("重试") { load(rangeChanged: true) }
                    }
                }
                .listRowBackground(Color.clear)
            } else if loaded && records.isEmpty {
                Section { emptyState }
                    .listRowBackground(Color.clear)
            } else {
                ForEach(LedgerPresentation.groups(records)) { group in
                    Section {
                        ForEach(group.transactions, id: \.id) { record in
                            LedgerRecordRow(record: record, accountNames: accountNames, accountCurrencies: accountCurrencies,
                                            showsCategory: false)
                                .onTapGesture {
                                    if isBeta && record.isAwaitingCharge { fillingID = record.id } else { detailID = record.id }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint(isBeta && record.isAwaitingCharge ? "填写实际扣款" : "查看这笔交易的详情")
                                .accessibilityIdentifier("categoryTransactionRow")
                        }
                    } header: {
                        let day = try? CategoryDetailReader.magnitude(group.transactions, lines: accountCurrencies)
                        if isBeta {
                            BetaSectionTitle(title: LedgerPresentation.dayTitle(group.date)) {
                                if let day {
                                    ChatAmount(currency: route.currency,
                                               number: Money.unsignedGrouped(day, currency: route.currency), size: 15)
                                }
                            }
                        } else {
                            HStack {
                                Text(LedgerPresentation.dayTitle(group.date))
                                Spacer()
                                if let day {
                                    Text(AmountStyle.magnitude(day, currency: route.currency)).monospacedDigit()
                                }
                            }
                            .textCase(nil)
                        }
                    }
                }
            }
        }
        .listSectionSpacing(16)
        .accessibilityIdentifier("categoryDetailList")
        .navigationTitle(route.name)
        .innerTitleMode()
        .toolbar {
            if !isBeta {
                ToolbarItem(placement: .principal) { Text("") }
                ToolbarItem(placement: .topBarTrailing) { rangeMenu }
            }
        }
        .navigationDestination(item: $detailID) { id in
            TransactionDetailView(transactionID: id)
        }
        .chargeEditor(for: $fillingID) { load(rangeChanged: false) }
        .sheet(isPresented: $showsManualEntry, onDismiss: { load(rangeChanged: true) }) {
            ManualTransactionView(draft: prefilledDraft) { }
        }
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .onAppear { load(rangeChanged: false) }
        .onChange(of: range) { _, _ in load(rangeChanged: true) }
        .onChange(of: startDate) { _, _ in load(rangeChanged: true) }
        .onChange(of: endDate) { _, _ in load(rangeChanged: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load(rangeChanged: false) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(route.income ? "收入分类" : "支出分类")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(route.name)
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("categoryDetailTitle")
            Text((route.income && totalCents > 0 ? "+" : "") + AmountStyle.magnitude(totalCents, currency: route.currency))
                .font(.system(size: 44, weight: .bold))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(totalCents == 0 ? .secondary : (route.income ? Color.green : Color.primary))
                .accessibilityLabel("合计")
                .accessibilityValue(Money.display(totalCents, currency: route.currency))
                .accessibilityIdentifier("categoryDetailTotal")
            Text("\(records.count) 笔 · \(periodText)")
                .font(.subheadline).foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityIdentifier("categoryDetailCount")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rangeMenu: some View {
        Menu {
            Picker("范围", selection: $range) {
                ForEach(LedgerRange.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(range.title)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 6)
        }
        .tint(.primary)
        .accessibilityIdentifier("categoryRange")
    }

    /// Screen 60: the name is the page's title, then the ranges and the total.
    private var betaHeader: some View {
        Section {
            BetaTabs(items: LedgerRange.allCases.map { .init(value: $0, title: $0.title, id: "categoryRange-\($0)") },
                     selection: $range)
                .listRowSeparator(.hidden)
                .betaRowSpacing(top: 0, bottom: 0)
            VStack(alignment: .leading, spacing: 6) {
                BetaTotal(currency: route.currency,
                          number: (route.income && totalCents > 0 ? "+" : "") + Money.unsignedGrouped(totalCents, currency: route.currency),
                          size: 48, color: route.income && totalCents > 0 ? ChatStyle.income : ChatStyle.text)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("合计")
                    .accessibilityValue(Money.display(totalCents, currency: route.currency))
                    .accessibilityIdentifier("categoryDetailTotal")
                Text([route.income ? String(localized: "收入") : String(localized: "支出"),
                      String(localized: "\(records.count) 笔"), periodText].joined(separator: AppText.comma))
                    .chatFont(16).foregroundStyle(ChatStyle.note)
                    .accessibilityIdentifier("categoryDetailCount")
            }
            .listRowSeparator(.hidden)
            .betaRowSpacing(top: 4, bottom: 8)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(route.income ? "\(periodWord)暂无“\(route.name)”收入" : "\(periodWord)暂无“\(route.name)”支出",
                  systemImage: route.income ? "tray" : "fork.knife")
        } description: {
            Text("此范围仅统计已入账的交易。")
        } actions: {
            if route.category != nil {
                Button(route.income ? "新增\(route.name)收入" : "新增\(route.name)支出") { showsManualEntry = true }
                    .primaryActionStyle()
                    .accessibilityIdentifier("categoryAddTransaction")
            }
        }
        .accessibilityIdentifier("categoryDetailEmpty")
    }

    private var periodWord: String {
        switch range {
        case .yesterday: String(localized: "昨天")
        case .today: String(localized: "今天")
        case .month: String(localized: "本月")
        case .year: String(localized: "今年")
        case .custom: String(localized: "所选期间")
        }
    }

    /// "11月1日–11月12日": the range clipped to today, like the design.
    private var periodText: String {
        guard let interval else { return String(localized: "日期范围无效") }
        let calendar = LedgerTransaction.transactionCalendar
        let last = min(interval.end.addingTimeInterval(-1), max(interval.start, LedgerClock.now))
        let start = TransactionDetailReader.format(interval.start, "M月d日")
        let end = TransactionDetailReader.format(calendar.startOfDay(for: last), "M月d日")
        return start == end ? start : start + "–" + end
    }

    private var prefilledDraft: ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.type = route.income ? .personalIncome : .personalExpense
        draft.currency = route.currency
        if let category = route.category { draft.category = category }
        return draft
    }

    /// After an edit/deletion empties the category, return to the ledger; a
    /// range the user just picked here instead shows the empty state.
    private func load(rangeChanged: Bool) {
        let hadRecords = !records.isEmpty
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            guard let interval else { throw FinancialSummaryDateError.invalidRange }
            let result = try CategoryDetailReader.load(route: route, interval: interval, in: context)
            records = result.records
            readContext = context
            totalCents = result.totalCents
            accountNames = (try? AccountStore.names(in: modelContext.container)) ?? [:]
            accountCurrencies = (try? AccountStore.currencies(in: modelContext.container)) ?? [:]
            loadFailed = false
            loaded = true
            if hadRecords && records.isEmpty && !rangeChanged { dismiss() }
        } catch {
            records = []
            totalCents = 0
            loadFailed = true
        }
    }
}
