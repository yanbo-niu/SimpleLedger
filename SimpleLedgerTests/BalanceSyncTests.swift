import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct BalanceSyncTests {
    private let day: TimeInterval = 24 * 60 * 60
    // 2026-11-04 (Wednesday) 10:00 Asia/Singapore.
    private let wednesday = Date(timeIntervalSince1970: 1_793_757_600)

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func defaults() -> UserDefaults {
        let name = "BalanceSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func insert(_ context: ModelContext, delta: Int64, account: UUID, createdAt: Date,
                        state: FinancialState = .approved) throws {
        let record = LedgerTransaction(transactionDate: createdAt, type: .balanceAdjustment,
                                       transactionDescription: "调整 \(delta)", amountCents: max(1, Int64(delta.magnitude)),
                                       originalInput: "", createdAt: createdAt)
        try record.setFinancials(TransactionFinancials(actualAmountCents: 0,
                                                       movements: [.init(accountID: account, deltaCents: delta)]),
                                 state: state)
        context.insert(record)
    }

    // MARK: Balance at a given time

    @Test func syncedBalanceCountsOnlyRecordsAtOrBeforeCutoff() throws {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 10_000)
        let cash = SGDAccount(name: "现金", type: .cash, initialBalanceCents: 500)
        context.insert(bank); context.insert(cash)
        try insert(context, delta: -1_000, account: bank.id, createdAt: wednesday.addingTimeInterval(-day))
        try insert(context, delta: -250, account: bank.id, createdAt: wednesday) // exactly at cutoff: included
        try insert(context, delta: -4_520, account: bank.id, createdAt: wednesday.addingTimeInterval(1))
        try insert(context, delta: 300, account: cash.id, createdAt: wednesday.addingTimeInterval(2 * day))
        try insert(context, delta: -9_999, account: bank.id, createdAt: wednesday.addingTimeInterval(-day), state: .needsReview)
        try context.save()

        let synced = try FinancialLedgerReader.load(in: store, recordedThrough: wednesday)
        let current = try FinancialLedgerReader.load(in: store)
        #expect(synced.balances[bank.id] == 8_750)
        #expect(synced.balances[cash.id] == 500)
        #expect(current.balances[bank.id] == 4_230)
        #expect(current.balances[cash.id] == 800)
        // Opening balances alone when the cutoff precedes every record.
        let before = try FinancialLedgerReader.load(in: store, recordedThrough: wednesday.addingTimeInterval(-10 * day))
        #expect(before.balances[bank.id] == 10_000)
        #expect(before.balances[cash.id] == 500)
    }

    // MARK: Auto sync schedule

    @Test func firstLaunchWithoutSyncTimeUsesNow() {
        #expect(BalanceSyncSchedule.resolve(lastSync: nil, now: wednesday) == wednesday)
        let store = BalanceSyncStore(defaults: defaults())
        #expect(store.lastSync == nil)
        #expect(store.refresh(now: wednesday) == wednesday)
        #expect(store.lastSync == wednesday)
        // A later refresh within the week keeps the first sync time.
        #expect(store.refresh(now: wednesday.addingTimeInterval(3 * day)) == wednesday)
    }

    @Test func notYetDueKeepsSyncTime() {
        let almost = wednesday.addingTimeInterval(7 * day - 1)
        #expect(BalanceSyncSchedule.resolve(lastSync: wednesday, now: almost) == wednesday)
        #expect(BalanceSyncSchedule.nextAutoSync(after: wednesday) == wednesday.addingTimeInterval(7 * day))
    }

    @Test func dueAdvancesToLatestElapsedNodeNotToNow() {
        let nextWednesday = wednesday.addingTimeInterval(7 * day)
        #expect(BalanceSyncSchedule.resolve(lastSync: wednesday, now: nextWednesday) == nextWednesday)
        // Opened on Friday: the sync time becomes this Wednesday, not Friday.
        let friday = nextWednesday.addingTimeInterval(2 * day + 5 * 3600)
        #expect(BalanceSyncSchedule.resolve(lastSync: wednesday, now: friday) == nextWednesday)
        #expect(BalanceSyncSchedule.dayText(nextWednesday) == "11月11日")
    }

    @Test func multipleWeeksUnopenedAdvancesToMostRecentNode() {
        let store = BalanceSyncStore(defaults: defaults())
        store.syncNow(wednesday)
        let fiveWeeksLater = wednesday.addingTimeInterval(5 * 7 * day + 3 * day)
        let expected = wednesday.addingTimeInterval(5 * 7 * day)
        #expect(store.refresh(now: fiveWeeksLater) == expected)
        #expect(store.lastSync == expected)
        #expect(BalanceSyncSchedule.dayText(expected) == "12月9日")
        #expect(BalanceSyncSchedule.dayText(BalanceSyncSchedule.nextAutoSync(after: expected)) == "12月16日")
    }

    @Test func manualSyncRestartsTheSevenDayCycle() {
        let store = BalanceSyncStore(defaults: defaults())
        store.syncNow(wednesday)
        let saturday = wednesday.addingTimeInterval(3 * day)
        store.syncNow(saturday)
        #expect(store.refresh(now: wednesday.addingTimeInterval(7 * day)) == saturday)
        #expect(BalanceSyncSchedule.nextAutoSync(after: saturday) == saturday.addingTimeInterval(7 * day))
    }

    // MARK: Summary

    @Test func summaryChangeSignAndText() throws {
        let less = try BalanceSyncSummary.make(synced: [10_000, 500], current: [5_480, 500])
        #expect(less.syncedTotalCents == 10_500)
        #expect(less.currentTotalCents == 5_980)
        #expect(less.changeCents == -4_520)
        #expect(less.direction == .decreased)
        #expect(less.changeText == "较上次同步减少 SGD 45.20")

        let more = try BalanceSyncSummary.make(synced: [1_000], current: [7_800])
        #expect(more.direction == .increased)
        #expect(more.changeText == "较上次同步增加 SGD 68.00")

        let same = try BalanceSyncSummary.make(synced: [-200, 300], current: [100])
        #expect(same.direction == .unchanged)
        #expect(same.changeText == "与上次同步持平")

        #expect(throws: FinancialError.overflow) {
            try BalanceSyncSummary.make(synced: [Int64.min], current: [Int64.max])
        }
    }

    // MARK: Data safety

    private struct RecordSnapshot: Equatable {
        let id: UUID, date: Date, description: String, financials: TransactionFinancials?
        let createdAt: Date, modifiedAt: Date
    }

    private func snapshot(_ store: ModelContainer) throws -> ([RecordSnapshot], [UUID: Int64], Int) {
        let context = ModelContext(store)
        let records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).map {
            RecordSnapshot(id: $0.id, date: $0.transactionDate, description: $0.transactionDescription,
                           financials: try? $0.readFinancials(), createdAt: $0.createdAt, modifiedAt: $0.modifiedAt)
        }
        let accounts = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<SGDAccount>()).map {
            ($0.id, $0.initialBalanceCents)
        })
        let raw = try context.fetchCount(FetchDescriptor<RawEntry>())
        return (records, accounts, raw)
    }

    @Test func syncingNeverChangesTransactionsAccountsOrRawEntries() throws {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 10_000)
        context.insert(bank)
        try insert(context, delta: -580, account: bank.id, createdAt: wednesday.addingTimeInterval(-day))
        try insert(context, delta: 2_000, account: bank.id, createdAt: wednesday.addingTimeInterval(day))
        context.insert(RawEntry(originalText: "今天午饭5.8", createdAt: wednesday))
        try context.save()

        let before = try snapshot(store)
        #expect(before.0.count == 2)
        let sync = BalanceSyncStore(defaults: defaults())
        sync.refresh(now: wednesday)
        sync.syncNow(wednesday.addingTimeInterval(2 * day))
        sync.refresh(now: wednesday.addingTimeInterval(30 * day))
        _ = try FinancialLedgerReader.load(in: store, recordedThrough: sync.lastSync)
        let after = try snapshot(store)
        #expect(after.0 == before.0)
        #expect(after.1 == before.1)
        #expect(after.2 == before.2)
    }
}
