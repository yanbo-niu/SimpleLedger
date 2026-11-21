import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

private final class ClearFixtureToken {}

/// 3.0 one-time clearing of old records (PROPOSAL 3.10, 用户 2026-11-21 选择),
/// run on the real v2.12 store after its upgrade.
@MainActor
struct Release30ClearTests {
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    private func upgradedFixture() throws -> (ModelContainer, URL) {
        let source = try #require(Bundle(for: ClearFixtureToken.self).url(forResource: "v2.12-real", withExtension: "store"))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Release30Clear-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: source, to: url)
        let configuration = ModelConfiguration(schema: SchemaV2.schema, url: url, cloudKitDatabase: .none)
        return (try StoreUpgrader.openContainer(configuration), url)
    }

    @Test func clearingKeepsEveryBalanceOriginalsAndCandidatesAndDeletesOnlyTransactions() throws {
        let (container, _) = try upgradedFixture()
        let before = try FinancialLedgerReader.load(in: container).balances
        #expect(OldRecordsClearing.isPending(container))

        #expect(try OldRecordsClearing.clear(in: container) == 10)
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RawEntry>()) == 4)
        #expect(try context.fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 3)
        let after = try FinancialLedgerReader.load(in: container).balances
        #expect(after == before)
        #expect(after[Self.id(1)] == 163_820 && after[Self.id(3)] == -480)
        let accounts = try context.fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.allSatisfy { $0.initialBalanceCents == before[$0.id] })
        #expect(!OldRecordsClearing.isPending(container))
        // An approved group keeps its receipt, so its original can never post again.
        #expect(try context.fetch(FetchDescriptor<PendingCandidateGroup>())
            .first { $0.id == Self.id(302) }?.hasValidCompletionReceipt == true)
    }

    @Test func aFailedSaveLeavesEverythingAndStillAsks() throws {
        enum Failure: Error { case simulated }
        let (container, _) = try upgradedFixture()
        let before = try FinancialLedgerReader.load(in: container)
        #expect(throws: OldRecordsClearingError.persistenceFailed) {
            try OldRecordsClearing.clear(in: container) { _ in throw Failure.simulated }
        }
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LedgerTransaction>()) == 10)
        #expect(try FinancialLedgerReader.load(in: container) == before)
        #expect(OldRecordsClearing.isPending(container))
    }

    @Test func clearedStoreAcceptsNew3Point0Records() throws {
        let (container, _) = try upgradedFixture()
        try OldRecordsClearing.clear(in: container)
        var draft = ManualTransactionDraft()
        draft.amountText = "5.80"
        draft.description = "午饭"
        draft.accountSelection = .account(Self.id(1))
        _ = try #require(try ManualTransactionSaver().save(draft, in: container))
        #expect(try FinancialLedgerReader.load(in: container).balances[Self.id(1)] == 163_240)
    }
}
