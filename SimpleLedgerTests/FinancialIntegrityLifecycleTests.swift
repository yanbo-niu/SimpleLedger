import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Stage 17: independently worked examples across the actual save/read boundary.
/// All stores are temporary; fixed transaction dates make results independent of today.
@MainActor
struct FinancialIntegrityLifecycleTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let configuration = url.map { ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func withDiskStore(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("stage17-lifecycle.store"))
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        LedgerTransaction.transactionCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func accounts(in store: ModelContainer, openings: [String] = ["1000", "200", "30"]) throws -> [UUID] {
        try openings.enumerated().map { index, amount in
            var draft = AccountDraft()
            draft.name = "同名 SGD 账户"
            try draft.setType(index == 2 ? .transportCard : .bank)
            draft.initialBalanceText = amount
            return try #require(try AccountSaver().save(draft, in: store))
        }
    }

    private func personal(_ amount: String, selection: ManualAccountSelection,
                          income: Bool = false) -> ManualTransactionDraft {
        var value = ManualTransactionDraft()
        value.date = date(2024, 2, 29)
        value.description = "同日独立记录"
        value.amountText = amount
        value.type = income ? .personalIncome : .personalExpense
        value.category = income ? .familyTransfer : .meal
        value.selectPayment(selection)
        return value
    }

    private func special(_ type: TransactionType, movements: [(UUID, String)]) -> ManualTransactionDraft {
        var value = personal("0", selection: .unspecified)
        value.type = type
        value.prepareForTypeChange(from: .personalExpense, availableAccountIDs: Set(movements.map(\.0)))
        value.movementDrafts = movements.map { ManualMovementDraft(accountID: $0.0, amountText: $0.1) }
        return value
    }

    private func records(in store: ModelContainer) throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    private func record(_ id: UUID, in store: ModelContainer) throws -> LedgerTransaction {
        try #require(try records(in: store).first { $0.id == id })
    }

    @MainActor
    private struct Expected {
        let balances: [Int64]
        let income: Int64
        let expense: Int64
        let net: Int64
    }

    private func verify(_ store: ModelContainer, accounts: [UUID], expected: Expected, count: Int) throws {
        let result = try FinancialLedgerReader.load(in: store)
        #expect(result.balances == Dictionary(uniqueKeysWithValues: zip(accounts, expected.balances)))
        #expect(result.incomeCents == expected.income)
        #expect(result.expenseCents == expected.expense)
        #expect(result.netCents == expected.net)
        #expect(result.excludedTransactionIDs.isEmpty)
        #expect(try records(in: store).count == count)
    }

    /// Each row is the expected running result, calculated from the master-plan
    /// A–L examples by hand, rather than from FinancialEngine or its output.
    private var goldenPrefixes: [Expected] {
        [
            Expected(balances: [100_000, 20_000, 3_000], income: 0, expense: 0, net: 0),
            Expected(balances: [99_420, 20_000, 3_000], income: 0, expense: 580, net: -580),
            Expected(balances: [99_420, 19_800, 3_000], income: 0, expense: 780, net: -780),
            Expected(balances: [99_420, 19_800, 3_000], income: 0, expense: 1_580, net: -1_580),
            Expected(balances: [99_420, 19_800, 3_000], income: 0, expense: 2_160, net: -2_160),
            Expected(balances: [149_420, 19_800, 3_000], income: 50_000, expense: 2_160, net: 47_840),
            Expected(balances: [148_220, 19_800, 3_000], income: 50_000, expense: 2_160, net: 47_840),
            Expected(balances: [158_220, 19_800, 3_000], income: 50_000, expense: 2_160, net: 47_840),
            Expected(balances: [153_220, 24_800, 3_000], income: 50_000, expense: 2_160, net: 47_840),
            Expected(balances: [151_220, 24_800, 5_000], income: 50_000, expense: 2_160, net: 47_840),
            Expected(balances: [153_220, 24_800, 5_000], income: 52_000, expense: 2_160, net: 49_840),
            Expected(balances: [151_220, 24_800, 5_000], income: 52_000, expense: 3_160, net: 48_840),
            Expected(balances: [152_220, 24_800, 5_000], income: 52_000, expense: 3_160, net: 48_840),
            Expected(balances: [152_220, 24_800, 4_875], income: 52_000, expense: 3_160, net: 48_840)
        ]
    }

    private func goldenDrafts(_ ids: [UUID]) -> [ManualTransactionDraft] {
        var partial = personal("10", selection: .account(ids[0]))
        partial.setCustomMovements(true)
        partial.movementDrafts[0].amountText = "-20"
        var refund = personal("20", selection: .account(ids[0]), income: true)
        refund.description = "购物退款"
        return [
            personal("5.8", selection: .account(ids[0])),
            personal("2", selection: .account(ids[1])),
            personal("8", selection: .rmb),
            personal("5.8", selection: .unspecified),
            personal("500", selection: .account(ids[0]), income: true),
            special(.nonPersonalPayment, movements: [(ids[0], "-12")]),
            special(.nonPersonalPayment, movements: [(ids[0], "+100")]),
            special(.internalTransfer, movements: [(ids[0], "-50"), (ids[1], "+50")]),
            special(.internalTransfer, movements: [(ids[0], "-20"), (ids[2], "+20")]),
            refund,
            partial,
            special(.nonPersonalPayment, movements: [(ids[0], "+10")]),
            special(.balanceAdjustment, movements: [(ids[2], "-1.25")])
        ]
    }

    @Test func mixedSameDateLedgerMatchesAllMasterPlanExamplesBeforeAndAfterReopen() throws {
        try withDiskStore { url in
            var ids: [UUID] = []
            var savedIDs: [UUID] = []
            try autoreleasepool {
                let store = try container(at: url)
                ids = try accounts(in: store)
                try verify(store, accounts: ids, expected: goldenPrefixes[0], count: 0)
                for (index, draft) in goldenDrafts(ids).enumerated() {
                    let saver = ManualTransactionSaver()
                    savedIDs.append(try #require(try saver.save(draft, in: store)))
                    #expect(try saver.save(draft, in: store) == nil)
                    try verify(store, accounts: ids, expected: goldenPrefixes[index + 1], count: index + 1)
                }
            }
            for _ in 0..<3 {
                try autoreleasepool {
                    let store = try container(at: url)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                    try verify(store, accounts: ids, expected: goldenPrefixes[13], count: 13)
                    let saved = try records(in: store)
                    #expect(Set(saved.map(\.id)) == Set(savedIDs))
                    #expect(Set(saved.map(\.transactionDate)) == [date(2024, 2, 29)])
                    #expect(LedgerPresentation.groups(saved).count == 1)
                    #expect(try record(savedIDs[2], in: store).readFinancials().paymentMethod == .rmb)
                    #expect(try record(savedIDs[3], in: store).readFinancials().paymentMethod == nil)
                    #expect(try record(savedIDs[10], in: store).readFinancials() == TransactionFinancials(
                        actualAmountCents: -1_000, movements: [.init(accountID: ids[0], deltaCents: -2_000)],
                        paymentMethod: .sgdAccount))
                    let openingAmounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
                    #expect(Dictionary(uniqueKeysWithValues: openingAmounts.map { ($0.id, $0.initialBalanceCents) })
                        == [ids[0]: 100_000, ids[1]: 20_000, ids[2]: 3_000])
                    #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
                }
            }
        }
    }

    @Test func deletingEveryFinancialKindAfterReopenRemovesOnlyItsOwnEffects() throws {
        try withDiskStore { url in
            var ids: [UUID] = []
            var savedIDs: [UUID] = []
            try autoreleasepool {
                let store = try container(at: url)
                ids = try accounts(in: store)
                for draft in goldenDrafts(ids) {
                    savedIDs.append(try #require(try ManualTransactionSaver().save(draft, in: store)))
                }
            }
            // Removing in reverse order must recover each independently known
            // prefix, including RMB/unspecified expenses and both transfer legs.
            for index in savedIDs.indices.reversed() {
                try autoreleasepool {
                    let store = try container(at: url)
                    try verify(store, accounts: ids, expected: goldenPrefixes[index + 1], count: index + 1)
                    let deleter = TransactionEditor()
                    #expect(try deleter.delete(id: savedIDs[index], in: store))
                    #expect(!(try deleter.delete(id: savedIDs[index], in: store)))
                    try verify(store, accounts: ids, expected: goldenPrefixes[index], count: index)
                    #expect(Set(try records(in: store).map(\.id)) == Set(savedIDs.prefix(index)))
                }
            }
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                try verify(store, accounts: ids, expected: goldenPrefixes[0], count: 0)
            }
        }
    }

    @Test func historicalDateEditsAndEqualSameDayEntriesDoNotDuplicateOrLoseMovements() throws {
        try withDiskStore { url in
            var ids: [UUID] = []
            var savedIDs: [UUID] = []
            let expected = Expected(balances: [98_840, 20_000, 3_000], income: 0, expense: 1_160, net: -1_160)
            try autoreleasepool {
                let store = try container(at: url)
                ids = try accounts(in: store)
                let sameDraft = personal("5.80", selection: .account(ids[0]))
                for _ in 0..<2 {
                    savedIDs.append(try #require(try ManualTransactionSaver().save(sameDraft, in: store)))
                }
                #expect(savedIDs[0] != savedIDs[1])
                try verify(store, accounts: ids, expected: expected, count: 2)
            }
            for historicalDate in [date(2000, 1, 1), date(2023, 12, 31), date(2024, 2, 29)] {
                try autoreleasepool {
                    let store = try container(at: url)
                    let original = try record(savedIDs[0], in: store)
                    let created = original.createdAt
                    let originalInput = original.originalInput
                    var edit = try LedgerReader.loadDraft(id: savedIDs[0], in: store)
                    edit.date = historicalDate
                    #expect(try TransactionEditor().update(id: savedIDs[0], draft: edit, in: store))
                    let after = try record(savedIDs[0], in: store)
                    #expect(after.transactionDate == historicalDate)
                    #expect(after.createdAt == created)
                    #expect(after.originalInput == originalInput)
                    try verify(store, accounts: ids, expected: expected, count: 2)
                    let groups = LedgerPresentation.groups(try records(in: store))
                    #expect(groups.count == (historicalDate == date(2024, 2, 29) ? 1 : 2))
                    #expect(Set(groups.flatMap(\.transactions).map(\.id)) == Set(savedIDs))
                }
            }
            try autoreleasepool {
                let store = try container(at: url)
                try verify(store, accounts: ids, expected: expected, count: 2)
                #expect(try TransactionEditor().delete(id: savedIDs[0], in: store))
                try verify(store, accounts: ids,
                           expected: Expected(balances: [99_420, 20_000, 3_000], income: 0, expense: 580, net: -580), count: 1)
                #expect(try records(in: store).map(\.id) == [savedIDs[1]])
            }
        }
    }

    @Test func openingCorrectionAndRenameWithExistingMovementsKeepIndependentAccountIdentity() throws {
        try withDiskStore { url in
            var ids: [UUID] = []
            var financials: [UUID: TransactionFinancials] = [:]
            try autoreleasepool {
                let store = try container(at: url)
                // 3.0: balances may not go negative, so both accounts start at 10.
                ids = try accounts(in: store, openings: ["10", "10"])
                let drafts = [personal("100", selection: .account(ids[0]), income: true),
                              personal("5", selection: .account(ids[1])),
                              special(.internalTransfer, movements: [(ids[0], "-20"), (ids[1], "20")]),
                              special(.balanceAdjustment, movements: [(ids[0], "-1.25")])]
                for draft in drafts { _ = try ManualTransactionSaver().save(draft, in: store) }
                try verify(store, accounts: ids,
                           expected: Expected(balances: [8_875, 2_500], income: 10_000, expense: 500, net: 9_500), count: 4)
                financials = try Dictionary(uniqueKeysWithValues: records(in: store).map { ($0.id, try $0.readFinancials()) })
                var correction = try #require(try accountDraft(ids[0], in: store))
                correction.initialBalanceText = "50"
                correction.name = "改名后的账户"
                correction.aliases = ["新别名"]
                let saver = AccountSaver()
                #expect(try saver.save(correction, id: ids[0], in: store) == ids[0])
                #expect(try saver.save(correction, id: ids[0], in: store) == nil)
            }
            for _ in 0..<3 {
                try autoreleasepool {
                    let store = try container(at: url)
                    try verify(store, accounts: ids,
                               expected: Expected(balances: [12_875, 2_500], income: 10_000, expense: 500, net: 9_500), count: 4)
                    #expect(try Dictionary(uniqueKeysWithValues: records(in: store).map { ($0.id, try $0.readFinancials()) }) == financials)
                    let snapshots = try AccountStore.load(in: store)
                    #expect(snapshots.first { $0.id == ids[0] }?.name == "改名后的账户")
                    #expect(try accountDraft(ids[0], in: store)?.initialBalanceText == "50.00")
                    #expect(try accountDraft(ids[1], in: store)?.initialBalanceText == "10.00")
                    #expect(snapshots.first { $0.id == ids[1] }?.name == "同名 SGD 账户")
                }
            }
        }
    }

    @Test func persistedPaymentChangesClearBothMovementSlotsAndNeverReviveHiddenEffects() throws {
        try withDiskStore { url in
            var ids: [UUID] = []
            var savedID: UUID?
            try autoreleasepool {
                let store = try container(at: url)
                ids = try accounts(in: store)
                var split = personal("10", selection: .account(ids[0]))
                split.setCustomMovements(true)
                split.movementDrafts = [.init(accountID: ids[0], amountText: "-12"),
                                       .init(accountID: ids[1], amountText: "3")]
                savedID = try ManualTransactionSaver().save(split, in: store)
                try verify(store, accounts: ids,
                           expected: Expected(balances: [98_800, 20_300, 3_000], income: 0, expense: 1_000, net: -1_000), count: 1)
            }
            let id = try #require(savedID)
            let steps: [(ManualAccountSelection, [Int64], [AccountMovement], PaymentMethod?)] = [
                (.rmb, [100_000, 20_000, 3_000], [], .rmb),
                (.unspecified, [100_000, 20_000, 3_000], [], nil),
                (.account(ids[2]), [100_000, 20_000, 2_000], [.init(accountID: ids[2], deltaCents: -1_000)], .sgdAccount),
                (.account(ids[1]), [100_000, 19_000, 3_000], [.init(accountID: ids[1], deltaCents: -1_000)], .sgdAccount),
                (.rmb, [100_000, 20_000, 3_000], [], .rmb)
            ]
            for (selection, balances, movements, paymentMethod) in steps {
                try autoreleasepool {
                    let store = try container(at: url)
                    var edit = try LedgerReader.loadDraft(id: id, in: store)
                    edit.selectPayment(selection)
                    #expect(!edit.usesCustomMovements)
                    #expect(edit.movementDrafts.isEmpty)
                    #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
                    let saved = try record(id, in: store)
                    #expect(try saved.readFinancials() == TransactionFinancials(
                        actualAmountCents: -1_000, movements: movements, paymentMethod: paymentMethod))
                    #expect(saved.movement2AccountID == nil)
                    #expect(saved.movement2DeltaCents == nil)
                    #expect(saved.movement1AccountID == movements.first?.accountID)
                    #expect(saved.movement1DeltaCents == movements.first?.deltaCents)
                    #expect(saved.sourceAccountID == movements.first?.accountID)
                    #expect(saved.destinationAccountID == nil)
                    try verify(store, accounts: ids,
                               expected: Expected(balances: balances, income: 0, expense: 1_000, net: -1_000), count: 1)
                }
            }
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                try verify(store, accounts: ids,
                           expected: Expected(balances: [100_000, 20_000, 3_000], income: 0, expense: 1_000, net: -1_000), count: 1)
                #expect(try TransactionEditor().delete(id: id, in: store))
                try verify(store, accounts: ids, expected: goldenPrefixes[0], count: 0)
            }
        }
    }
}
