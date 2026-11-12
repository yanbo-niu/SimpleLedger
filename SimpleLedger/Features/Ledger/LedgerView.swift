import SwiftData
import SwiftUI

/// Range options shown above the ledger; the summary and list share one interval.
enum LedgerRange: String, CaseIterable, Identifiable {
    case yesterday = "昨天", today = "今天", month = "本月", year = "今年", custom = "自定义"
    var id: Self { self }

    /// Singapore-calendar interval for the fixed ranges; nil for custom.
    /// "昨天" is the same previous-day interval the home row and notification use.
    func interval(relativeTo date: Date) -> DateInterval? {
        let calendar = LedgerTransaction.transactionCalendar
        switch self {
        case .yesterday: return FinancialSummaryCalendar.previousDay(relativeTo: date)
        case .today: return calendar.dateInterval(of: .day, for: date)
        case .month: return calendar.dateInterval(of: .month, for: date)
        case .year: return calendar.dateInterval(of: .year, for: date)
        case .custom: return nil
        }
    }
}

struct LedgerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var records: [LedgerTransaction] = []
    @State private var readContext: ModelContext?
    @State private var loadFailed = false
    @State private var accountNames: [UUID: String] = [:]
    @State private var selection = LedgerBatchSelection()
    @State private var deletionSession: LedgerBatchDeletionSession?
    @State private var pendingDeletion: LedgerBatchDeletionConfirmation?
    @State private var showsDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var deletionMessage: String?
    @State private var range: LedgerRange
    @State private var startDate = LedgerTransaction.transactionCalendar.dateInterval(of: .month, for: .now)!.start
    @State private var endDate = Date.now
    @State private var summary: FinancialSummary?
    @State private var summaryError: String?
    @State private var detailID: UUID?
    @State private var showsExport = false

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
        return records.filter { FinancialSummaryCalendar.contains($0.transactionDate, in: interval) }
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
                        "还没有记账记录",
                        systemImage: "book.closed",
                        description: Text("添加第一笔交易后，就能在这里查看。")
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
                    Text("仅可选择已批准交易。")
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
                    Text("这个范围内没有交易。")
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
                            if let expense = LedgerPresentation.dayExpenseCents(group.transactions), expense > 0 {
                                Text("支出 " + AmountStyle.magnitude(expense)).monospacedDigit()
                            }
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
            Button("知道了", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "请重新选择并确认。")
        }
    }

    private var eligibleIDs: Set<UUID> {
        Set(visibleRecords.filter { LedgerBatchDeletionSession.isEligible($0) }.map(\.id))
    }

    // MARK: Summary card and categories

    @ViewBuilder
    private var summarySections: some View {
        if let summary {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(periodLabel + " 个人支出")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("summaryPeriodTitle")
                        Text(AmountStyle.magnitude(summary.expenseCents))
                            .font(.system(size: 44, weight: .bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("个人支出")
                            .accessibilityValue(money(summary.expenseCents))
                            .accessibilityIdentifier("summaryExpense")
                    }
                    Divider()
                    HStack(alignment: .top) {
                        metric("个人收入", text: signed(summary.incomeCents), color: summary.incomeCents > 0 ? .green : .primary,
                               value: summary.incomeCents, id: "summaryIncome")
                        Spacer()
                        metric("净收支", text: signed(summary.netCents), color: .primary,
                               value: summary.netCents, id: "summaryNet")
                        Spacer()
                    }
                    HStack(spacing: 12) {
                        countText("支出", summary.expenseTransactionCount, id: "summaryExpenseCount")
                        countText("收入", summary.incomeTransactionCount, id: "summaryIncomeCount")
                        countText("共", summary.personalTransactionCount, id: "summaryPersonalCount")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } footer: {
                if !summary.excludedTransactionIDs.isEmpty {
                    Text("本期另有 \(summary.excludedTransactionIDs.count) 笔未确认或待复核账目未计入。")
                }
            }

            categorySection("支出分类", empty: "暂无支出", totals: summary.expenseCategories,
                            prefix: "summaryExpenseCategory", income: false)
            categorySection("收入分类", empty: "暂无收入", totals: summary.incomeCategories,
                            prefix: "summaryIncomeCategory", income: true)
        } else if let summaryError {
            Section("汇总暂不可用") {
                Text(summaryError).foregroundStyle(.secondary)
                Button("重试汇总", action: loadSummary)
                    .accessibilityIdentifier("summaryRetry")
            }
        }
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

    private func metric(_ title: String, text: String, color: Color, value: Int64, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(text).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(money(value))
        .accessibilityIdentifier(id)
    }

    private func countText(_ title: String, _ count: Int, id: String) -> some View {
        Text("\(title) \(count) 笔")
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title == "共" ? "个人收支总笔数" : "个人\(title)笔数")
            .accessibilityValue("\(count) 笔")
            .accessibilityIdentifier(id)
    }

    /// `totals` holds only categories that have at least one record in the
    /// range (in the fixed category order, 未分类 last), so a category with no
    /// record is hidden while one with records is shown even if it sums to 0.
    private func categorySection(_ title: String, empty: String,
                                 totals: [FinancialCategoryTotal], prefix: String, income: Bool) -> some View {
        Section(title) {
            if totals.isEmpty {
                Text(empty)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(prefix + "Empty")
            } else {
                ForEach(totals) { total in
                    categoryRow(total.category?.displayName ?? "未分类", cents: total.amountCents,
                                income: income, id: "\(prefix)-\(total.id)")
                }
            }
        }
    }

    private func categoryRow(_ name: String, cents: Int64, income: Bool, id: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text("S$" + SGDAmount.grouped(cents)).monospacedDigit()
                .foregroundStyle(cents == 0 ? Color.secondary : (income ? Color.green : Color.primary))
        }
        .foregroundStyle(cents == 0 ? Color.secondary : Color.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(money(cents))
        .accessibilityIdentifier(id)
    }

    private func money(_ cents: Int64) -> String { "SGD \(SGDAmount.formatted(cents))" }

    private func signed(_ cents: Int64) -> String {
        let text = AmountStyle.magnitude(cents)
        return cents > 0 ? "+" + text : (cents < 0 ? "−" + text : text)
    }

    private func loadSummary() {
        do {
            guard let interval else { throw FinancialSummaryDateError.invalidRange }
            summary = try FinancialSummaryReader.load(in: modelContext.container, startDate: interval.start,
                                                       endDate: interval.end.addingTimeInterval(-1))
            summaryError = nil
        } catch {
            summary = nil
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
            recordSummary(record)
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

    private func recordSummary(_ record: LedgerTransaction) -> some View {
        let description = Text(record.transactionDescription).font(.body)
        let amount = Text(record.actualAmountCents.map(AmountStyle.compact) ?? LedgerPresentation.amountText(for: record))
            .font(.body.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(AmountStyle.color(record.actualAmountCents ?? -1))

        return VStack(alignment: .leading, spacing: 5) {
            // The amount always stays on the first line at the trailing edge;
            // a long title wraps (up to 3 lines) in the remaining width.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                description
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                amount
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
            Text(categoryLine(record))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let values = try? record.readFinancials(),
               values.actualAmountCents == 0 || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
                ForEach(Array(values.movements.enumerated()), id: \.offset) { _, movement in
                    Text("\(accountNames[movement.accountID] ?? "账户不可用") \(AmountStyle.compact(movement.deltaCents))")
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let status = LedgerPresentation.financialStatusText(for: record) {
                Text(status).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func categoryLine(_ record: LedgerTransaction) -> String {
        var parts = [record.actualAmountCents == 0 || !(record.type == .personalExpense || record.type == .personalIncome)
                     ? "资金往来" : record.category?.displayName ?? "未分类"]
        if let merchant = record.merchantOrLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            parts.append(merchant)
        }
        if let values = try? record.readFinancials(), values.movements.count == 1,
           values.actualAmountCents != 0, values.movements[0].deltaCents == values.actualAmountCents {
            parts.append(accountNames[values.movements[0].accountID] ?? "账户不可用")
        } else if let payment = LedgerPresentation.paymentText(for: record),
                  (try? record.readFinancials().movements.isEmpty) != false {
            parts.append(payment)
        }
        return parts.joined(separator: " · ")
    }

    private func loadRecords() {
        cancelConfirmation()
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            accountNames = Dictionary(uniqueKeysWithValues:
                ((try? AccountStore.load(in: modelContext.container)) ?? []).map { ($0.id, $0.draft.name) })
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
