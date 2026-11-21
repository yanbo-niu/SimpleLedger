import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct DailySpendingReportTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private var reference: Date { date("2026-11-04T08:00:00+08:00") }
    private var yesterday: Date { date("2026-11-03T00:00:00+08:00") }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @discardableResult
    private func insert(_ cents: Int64, on day: Date? = nil, payment: PaymentMethod? = nil,
                        movements: [AccountMovement] = [], approved: Bool = true,
                        in context: ModelContext) throws -> LedgerTransaction {
        let record = LedgerTransaction(transactionDate: day ?? yesterday,
            type: cents < 0 ? .personalExpense : (cents > 0 ? .personalIncome : .nonPersonalPayment),
            category: cents < 0 ? .meal : (cents > 0 ? .otherIncome : nil),
            transactionDescription: "通知汇总测试", amountCents: 1, originalInput: "保留原始输入")
        try record.setFinancials(.init(actualAmountCents: cents, movements: movements, paymentMethod: payment),
                                 state: approved ? .approved : .needsReview)
        context.insert(record)
        return record
    }

    private func insertGroup(createdAt: Date, dates: [Date?], in context: ModelContext) -> PendingCandidateGroup {
        let raw = RawEntry(originalText: "午饭5.80", createdAt: createdAt, status: .needsReview)
        context.insert(raw)
        let source = RawEntrySourceSnapshot(raw)
        let candidates = dates.map { day in
            ParsedTransactionCandidate(id: UUID(), transactionDate: day, type: .personalExpense,
                category: .meal, transactionDescription: "午饭", actualAmountCents: -580,
                amountBasis: .explicitSGDEquivalent, paymentMethod: .rmb, movements: [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText,
                ambiguities: day == nil ? ["日期待补充"] : [])
        }
        let group = PendingCandidateGroup(parsed: ParsedCandidateGroup(id: UUID(), source: source,
            candidates: candidates, ambiguities: []))
        context.insert(group)
        for (index, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: group.id,
                sourceRawEntryID: source.id, position: index))
        }
        return group
    }

    private func report(_ store: ModelContainer, at date: Date? = nil) throws -> DailySpendingReport {
        try DailySpendingReportReader.load(in: store, relativeTo: date ?? reference)
    }

    @Test func zeroSpendingHasExplicitDateTimeAndZeroValues() throws {
        let result = try report(container())
        #expect(result.state == .complete(expenseTransactionCount: 0, expenseByCurrency: [:]))
        #expect(result.interval.start == yesterday)
        #expect(result.interval.end == date("2026-11-04T00:00:00+08:00"))
        #expect(result.calculatedAt == reference)
        #expect(result.dateText == "2026年11月3日")
        #expect(result.calculationTimeText == "2026-11-04 08:00:00")
        #expect(Money.formatted(0) == "0.00")
    }

    @Test func approvedPersonalExpenseUsesActualAndIncludesRMBButExcludesMovementsAndRefunds() throws {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10000)
        let cash = SGDAccount(name: "现金", type: .cash, initialBalanceCents: 0)
        context.insert(bank)
        context.insert(cash)
        try insert(-800, payment: .rmb, in: context)
        try insert(-200, in: context)
        try insert(-1000, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -2000)], in: context)
        try insert(0, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -1200)], in: context)
        try insert(0, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: 10000)], in: context)
        try insert(0, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -5000),
                                                      .init(accountID: cash.id, deltaCents: 5000)], in: context)
        try insert(0, payment: .sgdAccount, movements: [.init(accountID: cash.id, deltaCents: 123)], in: context)
        try insert(2000, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: 2000)], in: context)
        try insert(-9999, on: reference, in: context)
        try context.save()
        let before = try FinancialLedgerReader.load(in: store)
        #expect(try report(store).state == .complete(expenseTransactionCount: 3, expenseByCurrency: ["SGD": 2000]))
        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.balances == before.balances)
        #expect(after.incomeCents == before.incomeCents)
        #expect(after.expenseCents == before.expenseCents)
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 9)
    }

    @Test func everyOriginalStateWithoutReceiptBlocksPartialSpending() throws {
        for state in RawEntryStatus.allCases {
            let store = try container()
            let context = ModelContext(store)
            try insert(-580, in: context)
            let raw = RawEntry(originalText: "待处理", createdAt: yesterday, status: state,
                               linkedTransactionIDs: state == .succeeded ? [UUID()] : [])
            context.insert(raw)
            try context.save()
            let result = try report(store)
            guard case .unfinished(let work) = result.state else {
                Issue.record("未完成原文不能显示部分合计")
                continue
            }
            #expect(work.sourceIDs == [raw.id])
            #expect(work.hasUnfinishedWork)
        }
    }

    @Test func candidateTransactionDayBlocksEvenWhenSourceWasCreatedEarlier() throws {
        let store = try container()
        let context = ModelContext(store)
        let group = insertGroup(createdAt: date("2026-11-01T12:00:00+08:00"), dates: [yesterday], in: context)
        try insert(-100, in: context)
        try context.save()
        guard case .unfinished(let work) = try report(store).state else {
            Issue.record("昨日未批准候选必须优先提醒")
            return
        }
        #expect(work.sourceIDs.isEmpty)
        #expect(work.candidateIDs == Set(group.candidateIDs))
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func unknownCandidateDateUsesSourceDateAndCannotInventZeroCompletion() throws {
        let store = try container()
        let context = ModelContext(store)
        let group = insertGroup(createdAt: yesterday, dates: [nil], in: context)
        try context.save()
        guard case .unfinished(let work) = try report(store).state else {
            Issue.record("未知日期候选仍未完成")
            return
        }
        #expect(work.sourceIDs == [group.sourceRawEntryID])
        #expect(work.candidateIDs == Set(group.candidateIDs))
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func realApprovalAndEmptyCompletionUnlockThenDeletionDoesNotReopenWork() throws {
        let store = try container()
        let context = ModelContext(store)
        let group = insertGroup(createdAt: yesterday, dates: [yesterday, yesterday], in: context)
        let empty = insertGroup(createdAt: yesterday, dates: [], in: context)
        try context.save()
        guard case .unfinished = try report(store).state else {
            Issue.record("批准前必须未完成")
            return
        }
        let review = CandidateReviewStore()
        for id in [group.id, empty.id] {
            let request = try review.prepareApproval(groupID: id, expectedRevision: 0, in: store)
            _ = try review.approve(request, in: store)
        }
        #expect(try report(store).state == .complete(expenseTransactionCount: 2, expenseByCurrency: ["SGD": 1160]))
        let cleanup = ModelContext(store)
        cleanup.autosaveEnabled = false
        for record in try cleanup.fetch(FetchDescriptor<LedgerTransaction>()) { cleanup.delete(record) }
        for raw in try cleanup.fetch(FetchDescriptor<RawEntry>()) { cleanup.delete(raw) }
        try cleanup.save()
        #expect(try report(store).state == .complete(expenseTransactionCount: 0, expenseByCurrency: [:]))
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 2)
    }

    @Test func excludedFormalRecordsPreventCompleteClaimAndDoNotExposePartialTotal() throws {
        let store = try container()
        let context = ModelContext(store)
        try insert(-580, in: context)
        try insert(-9999, approved: false, in: context)
        try context.save()
        #expect(try report(store).state == .needsReview(transactionCount: 1))
    }

    @Test func unfinishedWorkTakesPrecedenceEvenOverMalformedApprovedFinance() throws {
        let store = try container()
        let context = ModelContext(store)
        try insert(-100, payment: .sgdAccount, movements: [.init(accountID: UUID(), deltaCents: -100)], in: context)
        context.insert(RawEntry(originalText: "尚未转录", createdAt: yesterday))
        try context.save()
        guard case .unfinished = try report(store).state else {
            Issue.record("未完成检查应先于金额核算")
            return
        }
    }

    @Test func midnightMonthYearAndLeapBoundariesUseSingaporeCalendarNotRollingHours() throws {
        for (time, expectedDay) in [
            ("2027-01-01T00:00:00+08:00", "2026-12-31T00:00:00+08:00"),
            ("2024-03-01T23:59:59+08:00", "2024-02-29T00:00:00+08:00"),
            ("2026-03-01T08:00:00+08:00", "2026-02-28T00:00:00+08:00")
        ] {
            let store = try container()
            let context = ModelContext(store)
            let start = date(expectedDay)
            let next = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: 1, to: start)!
            try insert(-100, on: start, in: context)
            try insert(-200, on: next, in: context)
            try insert(-400, on: start.addingTimeInterval(-1), in: context)
            context.insert(RawEntry(originalText: "今日未完成不属于昨天", createdAt: next))
            context.insert(RawEntry(originalText: "前日未完成不属于昨天", createdAt: start.addingTimeInterval(-1)))
            try context.save()
            let result = try report(store, at: date(time))
            #expect(result.interval == DateInterval(start: start, end: next))
            #expect(result.state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 100]))
        }
    }

    @Test func genericReminderOpenedOnLaterDayRecalculatesThatDaysYesterday() throws {
        let store = try container()
        let context = ModelContext(store)
        try insert(-580, on: yesterday, in: context)
        try insert(-800, on: reference, payment: .rmb, in: context)
        try context.save()
        #expect(try report(store).state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 580]))
        let later = try report(store, at: date("2026-11-05T02:00:00Z"))
        #expect(later.interval.start == date("2026-11-04T00:00:00+08:00"))
        #expect(later.state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 800]))
    }

    @Test func freshReadsReflectHistoricalEditsDeletionAndNewUnfinishedWork() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let record = try insert(-100, in: context)
        try context.save()
        #expect(try report(store).state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 100]))
        try record.setFinancials(.init(actualAmountCents: -850, movements: [], paymentMethod: .rmb), state: .approved)
        try context.save()
        #expect(try report(store).state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 850]))
        context.delete(record)
        try context.save()
        #expect(try report(store).state == .complete(expenseTransactionCount: 0, expenseByCurrency: [:]))
        context.insert(RawEntry(originalText: "刚补录的昨日原文", createdAt: yesterday))
        try context.save()
        guard case .unfinished = try report(store).state else {
            Issue.record("新原文应使旧完整结果失效")
            return
        }
    }

    @Test func unsavedOtherContextCannotContaminateOrBeCommittedByReading() throws {
        let store = try container()
        let saved = ModelContext(store)
        let record = try insert(-580, in: saved)
        try saved.save()
        let dirty = ModelContext(store)
        dirty.autosaveEnabled = false
        let row = try #require(try dirty.fetch(FetchDescriptor<LedgerTransaction>()).first { $0.id == record.id })
        dirty.delete(row)
        dirty.insert(RawEntry(originalText: "未保存原文", createdAt: yesterday))
        try insert(-9900, in: dirty)
        for _ in 0..<3 {
            #expect(try report(store).state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 580]))
        }
        #expect(dirty.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @Test func overflowAndMissingAccountFailWithoutReturningZeroOrOldTotals() throws {
        for missingAccount in [false, true] {
            let store = try container()
            let context = ModelContext(store)
            try insert(-100, in: context)
            try context.save()
            #expect(try report(store).state == .complete(expenseTransactionCount: 1, expenseByCurrency: ["SGD": 100]))
            if missingAccount {
                try insert(-580, payment: .sgdAccount, movements: [.init(accountID: UUID(), deltaCents: -580)], in: context)
            } else {
                try insert(Int64.min, in: context)
            }
            try context.save()
            #expect(throws: missingAccount ? FinancialError.accountNotFound : FinancialError.overflow) {
                try report(store)
            }
        }
    }

    @Test func preciseLargeIntegerAmountSurvivesDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("daily-report.store")
        try autoreleasepool {
            let store = try container(at: url)
            let context = ModelContext(store)
            try insert(-9_007_199_254_740_993, payment: .rmb, in: context)
            try context.save()
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try report(store).state == .complete(expenseTransactionCount: 1,
                                                            expenseByCurrency: ["SGD": 9_007_199_254_740_993]))
                #expect(Money.formatted(9_007_199_254_740_993) == "90071992547409.93")
            }
        }
    }

    @Test func invalidReferenceDateIsRejectedBeforeCalendarAndFinancialReads() throws {
        let store = try container()
        #expect(throws: FinancialSummaryDateError.invalidDate) {
            try report(store, at: Date(timeIntervalSinceReferenceDate: Double.greatestFiniteMagnitude))
        }
    }
}
