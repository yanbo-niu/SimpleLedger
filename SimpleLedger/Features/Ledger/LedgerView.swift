import SwiftData
import SwiftUI

struct LedgerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var records: [LedgerTransaction] = []
    @State private var readContext: ModelContext?
    @State private var loadFailed = false
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountCurrencies: [UUID: String] = [:]
    @State private var foreignPending = 0
    @State private var selection = LedgerBatchSelection()
    @State private var deletionSession: LedgerBatchDeletionSession?
    @State private var pendingDeletion: LedgerBatchDeletionConfirmation?
    @State private var showsDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var deletionMessage: String?
    @State private var range: LedgerRange
    @State private var startDate = LedgerTransaction.transactionCalendar.dateInterval(of: .month, for: .now)!.start
    @State private var endDate = Date.now
    @State private var summaries: CurrencySummaries?
    /// nil: every location (所在地：全部).
    @State private var locationFilter: String?
    /// The currency the category lists show (one at a time, design 10).
    @State private var categoryCurrency: String?
    @State private var summaryError: String?
    @State private var detailID: UUID?
    @State private var showsExport = false
    @State private var categoryRoute: CategoryRoute?

    var title = "账本"

    /// Every entry opens on a fresh range (default 今天); the last choice is not remembered.
    init(initialRange: LedgerRange = .today, title: String = "账本") {
        _range = State(initialValue: initialRange)
        self.title = title
    }

    /// The selected Singapore-calendar interval; nil when the custom range is invalid.
    private var interval: DateInterval? {
        if range == .custom {
            return try? FinancialSummaryCalendar.customInterval(startDate: startDate, endDate: endDate)
        }
        return range.interval(relativeTo: .now)
    }

    private var visibleRecords: [LedgerTransaction] {
        guard let interval else { return [] }
        return records.filter {
            FinancialSummaryCalendar.contains($0.transactionDate, in: interval)
                && (locationFilter == nil || $0.locationCode == locationFilter)
        }
    }

    var body: some View {
        List {
            Section {
                Picker("范围", selection: $range) {
                    ForEach(LedgerRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .disabled(selection.isSelecting)
                .accessibilityIdentifier("summaryPeriod")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                filterRow
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            if range == .custom {
                Section {
                    dateField("开始", selection: $startDate, id: "summaryStartDate")
                    dateField("结束", selection: $endDate, id: "summaryEndDate")
                } footer: {
                    Text("包含开始和结束日期当天，按新加坡自然日统计。")
                }
            }

            if !loadFailed && records.isEmpty {
                Section {
                    ContentUnavailableView(
                        "暂无交易",
                        systemImage: "book.closed",
                        description: Text("添加交易后将显示在这里。")
                    )
                    .accessibilityIdentifier("ledgerEmptyState")
                }
                .listRowBackground(Color.clear)
            }

            if selection.isSelecting {
                Section {
                    SelectAllBar(
                        selectedIDs: $selection.selectedIDs,
                        selectableIDs: eligibleIDs,
                        unit: "笔",
                        totalSuffix: "可选",
                        isDisabled: loadFailed || pendingDeletion != nil,
                        countIdentifier: "ledgerSelectionCount"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } footer: {
                    Text("仅可选择已入账的交易。")
                }
                .listRowBackground(Color.clear)
            } else {
                summarySections
            }

            if loadFailed {
                Section {
                    ContentUnavailableView {
                        Label("无法读取账本", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("请重试读取本机保存的记录。")
                    } actions: {
                        Button("重试", action: loadRecords)
                    }
                }
                .listRowBackground(Color.clear)
            } else if records.isEmpty {
                EmptyView()
            }
            if let deletionMessage {
                Section {
                    Text(deletionMessage)
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("ledgerDeletionResult")
                }
            }
            if loadFailed || records.isEmpty {
                EmptyView()
            } else if visibleRecords.isEmpty {
                Section {
                    Text("所选时间范围内暂无交易。")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ledgerRangeEmpty")
                }
            } else {
                ForEach(LedgerPresentation.groups(visibleRecords)) { group in
                    Section {
                        ForEach(group.transactions, id: \.id) { record in
                            row(record)
                        }
                    } header: {
                        HStack {
                            Text(LedgerPresentation.dayTitle(group.date))
                                .accessibilityIdentifier("ledgerDateHeader")
                            Spacer()
                            // 3.0: one right-aligned line per currency, never added up.
                            VStack(alignment: .trailing, spacing: 2) {
                                ForEach(LedgerPresentation.dayExpenses(group.transactions), id: \.currency) { total in
                                    Text(Money.display(total.cents, currency: total.currency)).monospacedDigit()
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("ledgerDayTotal")
                        }
                        .textCase(nil)
                    }
                }
            }
        }
        .listSectionSpacing(16)
        .accessibilityIdentifier("ledgerList")
        .bottomActionBar(isPresented: selection.isSelecting) {
            Button(role: .destructive, action: prepareDeletion) {
                Label("删除 \(selection.selectedIDs.count) 笔", systemImage: "trash").primaryLabelFrame()
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(.red)
            .disabled(selection.selectedIDs.isEmpty || loadFailed || pendingDeletion != nil)
            .accessibilityIdentifier("ledgerDeleteSelected")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $detailID) { id in
            TransactionDetailView(transactionID: id)
        }
        .navigationDestination(item: $categoryRoute) { route in
            CategoryDetailView(route: route)
        }
        .sensoryFeedback(.selection, trigger: categoryRoute) { _, new in new != nil }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("完成", action: cancelSelection)
                        .fontWeight(.semibold)
                        .tint(.primary)
                        .accessibilityIdentifier("ledgerCancelSelection")
                } else {
                    Button { showsExport = true } label: {
                        Label("导出 CSV", systemImage: "square.and.arrow.up")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("ledgerCSVExport")
                    Button("选择") {
                        deletionMessage = nil
                        selection.begin()
                    }
                    .tint(.primary)
                    .disabled(loadFailed || eligibleIDs.isEmpty)
                    .accessibilityIdentifier("ledgerSelect")
                }
            }
        }
        .sheet(isPresented: $showsExport, onDismiss: loadRecords) {
            NavigationStack { CSVExportView() }
        }
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
        .onAppear(perform: loadRecords)
        .onDisappear(perform: cancelSelection)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadRecords() }
            else { cancelSelection() }
        }
        .onChange(of: range) { _, _ in loadSummary() }
        .onChange(of: startDate) { _, _ in loadSummary() }
        .onChange(of: endDate) { _, _ in loadSummary() }
        .alert("删除所选交易？", isPresented: $showsDeleteConfirmation, presenting: pendingDeletion) { request in
            Button("保留全部", role: .cancel, action: cancelConfirmation)
            Button("确认删除 \(request.count) 笔", role: .destructive) {
                confirmDeletion(request)
            }
            .accessibilityIdentifier("ledgerConfirmDeletion")
        } message: { request in
            Text("将永久删除选中的 \(request.count) 笔交易，此操作无法撤销。\n原文、待确认候选和处理结果均保留，账户余额与收支汇总将重新计算。")
        }
        .alert("无法删除交易", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("好", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "删除未完成，请重新选择后再试。")
        }
    }

    private var eligibleIDs: Set<UUID> {
        Set(visibleRecords.filter { LedgerBatchDeletionSession.isEligible($0) }.map(\.id))
    }

    // MARK: Summary card and categories

    /// Design 10: "📍 所在地：全部 ▾" and the selected date range.
    private var filterRow: some View {
        // Accessibility sizes: the range goes under the menu so neither wraps
        // into a narrow column.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Menu {
                Picker("所在地", selection: Binding(get: { locationFilter ?? "" },
                                                 set: { locationFilter = $0.isEmpty ? nil : $0; loadSummary() })) {
                    Text("全部").tag("")
                    ForEach(LocationTable.all) { Text($0.name).tag($0.code) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "mappin").font(.caption)
                    Text("所在地：\(locationFilter.map { LocationTable.name($0) } ?? "全部")")
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .font(.subheadline)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassEffect(.regular, in: Capsule())
            }
            .disabled(selection.isSelecting)
            .accessibilityLabel("所在地：\(locationFilter.map { LocationTable.name($0) } ?? "全部")")
            .accessibilityIdentifier("summaryLocation")
            Text(rangeText).font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("summaryRangeText")
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rangeText: String {
        guard let interval else { return "" }
        let last = interval.end.addingTimeInterval(-1)
        let first = TransactionDetailReader.format(interval.start, "M月d日")
        let end = TransactionDetailReader.format(last, "M月d日")
        return first == end ? first : "\(first)–\(end)"
    }

    @ViewBuilder
    private var summarySections: some View {
        if let summaries {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(periodLabel + " 个人支出")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("summaryPeriodTitle")
                    totalRows(summaries.expenses.map { ($0.currency, $0.summary.expenseCents) },
                              income: false, empty: "暂无支出")
                    Divider()
                    Text(periodLabel + " 个人收入")
                        .font(.subheadline).foregroundStyle(.secondary)
                    totalRows(summaries.incomes.map { ($0.currency, $0.summary.incomeCents) },
                              income: true, empty: "暂无收入")
                }
                .padding(.vertical, 6)
            } footer: {
                if !summaries.excludedTransactionIDs.isEmpty {
                    Text("本期另有 \(summaries.excludedTransactionIDs.count) 笔待核对的交易未计入。")
                }
            }

            Section { ForeignActivityEntryRow(pendingCount: foreignPending) }
            let currency = shownCategoryCurrency(summaries)
            let summary = summaries.summary(for: currency)
            categorySection("支出分类", empty: "暂无支出", totals: summary?.expenseCategories ?? [],
                            prefix: "summaryExpenseCategory", income: false, currency: currency,
                            choices: summaries.currencies)
            categorySection("收入分类", empty: "暂无收入", totals: summary?.incomeCategories ?? [],
                            prefix: "summaryIncomeCategory", income: true, currency: currency, choices: [])
        } else if let summaryError {
            Section("汇总暂不可用") {
                Text(summaryError).foregroundStyle(.secondary)
                Button("重试汇总", action: loadSummary)
                    .accessibilityIdentifier("summaryRetry")
            }
        }
    }

    /// One full-width line per currency: code left, large amount right; no
    /// wrapping or shrinking (design 10). Only currencies with records.
    @ViewBuilder
    private func totalRows(_ totals: [(String, Int64)], income: Bool, empty: String) -> some View {
        if totals.isEmpty {
            Text(empty).foregroundStyle(.secondary)
                .accessibilityIdentifier(income ? "summaryIncomeEmpty" : "summaryExpenseEmpty")
        } else {
            ForEach(totals, id: \.0) { code, cents in
                HStack(alignment: .firstTextBaseline) {
                    Text(code).font(.body).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text((income && cents > 0 ? "+" : "") + Money.grouped(cents, currency: code))
                        .font(.system(size: 30, weight: .bold)).monospacedDigit()
                        .foregroundStyle(income && cents > 0 ? Color.green : Color.primary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(income ? "个人收入" : "个人支出")
                .accessibilityValue(income ? Money.displaySigned(cents, currency: code) : Money.display(cents, currency: code))
                .accessibilityIdentifier((income ? "summaryIncome-" : "summaryExpense-") + code)
            }
        }
    }

    /// The chosen currency if it still has records, else the first one.
    private func shownCategoryCurrency(_ summaries: CurrencySummaries) -> String {
        if let categoryCurrency, summaries.currencies.contains(categoryCurrency) { return categoryCurrency }
        return summaries.currencies.first ?? CurrencyTable.legacyCode
    }

    /// At accessibility sizes a compact picker's full date can overflow the
    /// row; native wheels keep each component selectable.
    @ViewBuilder
    private func dateField(_ title: String, selection: Binding<Date>, id: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).accessibilityIdentifier(id + "Label")
                DatePicker(title, selection: selection, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .accessibilityIdentifier(id)
            }
        } else {
            DatePicker(title, selection: selection, displayedComponents: .date)
                .accessibilityIdentifier(id)
        }
    }

    private var periodLabel: String {
        switch range {
        case .yesterday: return "昨天"
        case .today: return "今天"
        case .month: return TransactionDetailReader.format(.now, "M月")
        case .year: return TransactionDetailReader.format(.now, "yyyy年")
        case .custom:
            return TransactionDetailReader.format(startDate, "M月d日") + "–" + TransactionDetailReader.format(endDate, "M月d日")
        }
    }

    /// `totals` holds only categories that have at least one record in the
    /// range (in the fixed category order, 未分类 last), so a category with no
    /// record is hidden while one with records is shown even if it sums to 0.
    /// 3.0: one currency at a time; the currency buttons appear only when more
    /// than one currency has records (design 10).
    private func categorySection(_ title: String, empty: String, totals: [FinancialCategoryTotal],
                                 prefix: String, income: Bool, currency: String, choices: [String]) -> some View {
        Section {
            if choices.count > 1 {
                currencyButtons(choices, selected: currency)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            if totals.isEmpty {
                Text(empty)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(prefix + "Empty")
            } else {
                ForEach(totals) { total in
                    Button {
                        categoryRoute = CategoryRoute(income: income, category: total.category, range: range,
                                                      startDate: startDate, endDate: endDate,
                                                      currency: currency, location: locationFilter)
                    } label: {
                        categoryRow(total.category?.displayName ?? "未分类", cents: total.amountCents,
                                    currency: currency, income: income, id: "\(prefix)-\(total.id)")
                    }
                    .disabled(selection.isSelecting)
                }
            }
        } header: {
            Text(title)
        }
    }

    /// Capsules in one row; it scrolls sideways instead of wrapping at large text.
    private func currencyButtons(_ codes: [String], selected: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(codes, id: \.self) { code in
                    let isSelected = code == selected
                    Button { categoryCurrency = code } label: {
                        Text(code)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(isSelected ? Color.blue : Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(selection.isSelecting)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("summaryCurrency-\(code)")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryRow(_ name: String, cents: Int64, currency: String, income: Bool, id: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            MoneyText(cents: cents, currency: currency)
                .foregroundStyle(cents == 0 ? Color.secondary : (income ? Color.green : Color.primary))
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .foregroundStyle(cents == 0 ? Color.secondary : Color.primary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Money.display(cents, currency: currency))
        .accessibilityHint("查看该分类明细")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }

    private func loadSummary() {
        do {
            guard let interval else { throw FinancialSummaryDateError.invalidRange }
            summaries = try FinancialSummaryReader.loadAll(in: modelContext.container, interval: interval,
                                                           location: locationFilter)
            summaryError = nil
        } catch {
            summaries = nil
            summaryError = error.localizedDescription
        }
        selection.reconcile(eligibleIDs: eligibleIDs)
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ record: LedgerTransaction) -> some View {
        let selectable = LedgerBatchDeletionSession.isEligible(record)
        let selected = selection.selectedIDs.contains(record.id)
        HStack(spacing: 12) {
            if selection.isSelecting {
                SelectionCircle(state: selectable ? (selected ? .selected : .unselected) : .unavailable)
            }
            LedgerRecordRow(record: record, accountNames: accountNames, accountCurrencies: accountCurrencies)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selection.isSelecting {
                guard selectable else { return }
                if selected { selection.selectedIDs.remove(record.id) } else { selection.selectedIDs.insert(record.id) }
            } else {
                detailID = record.id
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selection.isSelecting ? "" : "查看这笔交易的详情")
        .accessibilityIdentifier("savedTransactionRow")
    }

    private func cancelConfirmation() {
        deletionSession?.cancel()
        deletionSession = nil
        pendingDeletion = nil
        showsDeleteConfirmation = false
    }

    private func cancelSelection() {
        cancelConfirmation()
        selection.cancel()
    }

    private func prepareDeletion() {
        guard selection.isSelecting, !selection.selectedIDs.isEmpty, !loadFailed else { return }
        cancelConfirmation()
        do {
            let session = try LedgerBatchDeletionSession(records: records, selectedIDs: selection.selectedIDs)
            let request = try session.prepareDeletion(in: modelContext.container)
            deletionSession = session
            pendingDeletion = request
            showsDeleteConfirmation = true
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? "无法读取所选交易，请重新选择。"
            loadRecords()
        }
    }

    private func confirmDeletion(_ request: LedgerBatchDeletionConfirmation) {
        guard let session = deletionSession, pendingDeletion?.id == request.id else { return }
        // Remove the UI authorization before the synchronous destructive call.
        deletionSession = nil
        pendingDeletion = nil
        showsDeleteConfirmation = false
        do {
            let count = try session.delete(confirmationID: request.id, in: modelContext.container)
            selection.cancel()
            deletionMessage = "已删除 \(count) 笔交易。原文、候选及其他交易均保留。"
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? "未能确认删除结果，请重新读取账本核对。"
        }
        loadRecords()
    }

    private func loadRecords() {
        cancelConfirmation()
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            accountNames = (try? AccountStore.names(in: modelContext.container)) ?? [:]
            accountCurrencies = (try? AccountStore.currencies(in: modelContext.container)) ?? [:]
            foreignPending = ForeignActivityReader.pendingCount(in: modelContext.container)
            readContext = context
            loadFailed = false
            selection.reconcile(eligibleIDs: eligibleIDs)
            loadSummary()
        } catch {
            selection.cancel()
            loadFailed = true
        }
    }

}
