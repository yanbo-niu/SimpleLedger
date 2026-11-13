import SwiftData
import SwiftUI

/// Which category row was tapped and the ledger range it was tapped in.
struct CategoryRoute: Hashable {
    let income: Bool
    let category: TransactionCategory?
    let range: LedgerRange
    let startDate: Date
    let endDate: Date

    var name: String { category?.displayName ?? "未分类" }
}

/// Approved formal transactions of one personal category within a range.
/// Membership uses `FinancialSummaryEngine.categoryKey`, the same rule as the
/// ledger's category totals, so the header always equals the tapped row.
enum CategoryDetailReader {
    struct Result {
        let records: [LedgerTransaction]
        let totalCents: Int64
    }

    static func load(route: CategoryRoute, interval: DateInterval, in context: ModelContext) throws -> Result {
        let records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).filter { record in
            guard FinancialSummaryCalendar.contains(record.transactionDate, in: interval),
                  FinancialLedgerReader.isApproved(record),
                  let values = try? record.readFinancials(),
                  let key = FinancialSummaryEngine.categoryKey(actualAmountCents: values.actualAmountCents,
                                                               category: record.category) else { return false }
            return key.income == route.income && key.category == route.category
        }
        return Result(records: records, totalCents: try magnitude(records))
    }

    static func magnitude(_ records: [LedgerTransaction]) throws -> Int64 {
        try FinancialEngine.checkedSum(records.map { record in
            let actual = try record.readFinancials().actualAmountCents
            let (value, overflow) = Int64.zero.subtractingReportingOverflow(actual)
            guard !overflow else { throw FinancialError.overflow }
            return actual < 0 ? value : actual
        })
    }
}

struct CategoryDetailView: View {
    let route: CategoryRoute
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var range: LedgerRange
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var records: [LedgerTransaction] = []
    // Keeps the fetched models' context alive while they are displayed.
    @State private var readContext: ModelContext?
    @State private var totalCents: Int64 = 0
    @State private var accountNames: [UUID: String] = [:]
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var detailID: UUID?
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
        return range.interval(relativeTo: .now)
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
            }

            if range == .custom {
                Section {
                    DatePicker("开始", selection: $startDate, displayedComponents: .date)
                        .accessibilityIdentifier("categoryStartDate")
                    DatePicker("结束", selection: $endDate, displayedComponents: .date)
                        .accessibilityIdentifier("categoryEndDate")
                } footer: {
                    Text("包含开始和结束日期当天，按新加坡自然日统计。")
                }
            }

            if loadFailed {
                Section {
                    ContentUnavailableView {
                        Label("无法读取这个分类", systemImage: "exclamationmark.triangle")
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
                            LedgerRecordRow(record: record, accountNames: accountNames, showsCategory: false)
                                .onTapGesture { detailID = record.id }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("查看这笔交易的详情")
                                .accessibilityIdentifier("categoryTransactionRow")
                        }
                    } header: {
                        HStack {
                            Text(LedgerPresentation.dayTitle(group.date))
                            Spacer()
                            if let day = try? CategoryDetailReader.magnitude(group.transactions) {
                                Text(AmountStyle.magnitude(day)).monospacedDigit()
                            }
                        }
                        .textCase(nil)
                    }
                }
            }
        }
        .listSectionSpacing(16)
        .accessibilityIdentifier("categoryDetailList")
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Text("") }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("范围", selection: $range) {
                        ForEach(LedgerRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(range.rawValue)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 6)
                }
                .tint(.primary)
                .accessibilityIdentifier("categoryRange")
            }
        }
        .navigationDestination(item: $detailID) { id in
            TransactionDetailView(transactionID: id)
        }
        .sheet(isPresented: $showsManualEntry, onDismiss: { load(rangeChanged: true) }) {
            ManualTransactionView(draft: prefilledDraft) { }
        }
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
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
            Text((route.income && totalCents > 0 ? "+" : "") + AmountStyle.magnitude(totalCents))
                .font(.system(size: 44, weight: .bold))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(totalCents == 0 ? .secondary : (route.income ? Color.green : Color.primary))
                .accessibilityLabel("合计")
                .accessibilityValue("SGD \(SGDAmount.formatted(totalCents))")
                .accessibilityIdentifier("categoryDetailTotal")
            Text("\(records.count) 笔 · \(periodText)")
                .font(.subheadline).foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityIdentifier("categoryDetailCount")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("\(periodWord)还没有「\(route.name)」的\(route.income ? "收入" : "支出")",
                  systemImage: route.income ? "tray" : "fork.knife")
        } description: {
            Text("这个范围内只统计已批准的正式交易。")
        } actions: {
            if route.category != nil {
                Button("记一笔\(route.name)\(route.income ? "收入" : "支出")") { showsManualEntry = true }
                    .primaryActionStyle()
                    .accessibilityIdentifier("categoryAddTransaction")
            }
        }
        .accessibilityIdentifier("categoryDetailEmpty")
    }

    private var periodWord: String {
        switch range {
        case .yesterday: "昨天"
        case .today: "今天"
        case .month: "本月"
        case .year: "今年"
        case .custom: "这段时间"
        }
    }

    /// "11月1日–11月12日": the range clipped to today, like the design.
    private var periodText: String {
        guard let interval else { return "日期范围无效" }
        let calendar = LedgerTransaction.transactionCalendar
        let last = min(interval.end.addingTimeInterval(-1), max(interval.start, .now))
        let start = TransactionDetailReader.format(interval.start, "M月d日")
        let end = TransactionDetailReader.format(calendar.startOfDay(for: last), "M月d日")
        return start == end ? start : start + "–" + end
    }

    private var prefilledDraft: ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.type = route.income ? .personalIncome : .personalExpense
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
            accountNames = Dictionary(((try? AccountStore.load(in: modelContext.container)) ?? []).map { ($0.id, $0.draft.name) },
                                      uniquingKeysWith: { first, _ in first })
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
