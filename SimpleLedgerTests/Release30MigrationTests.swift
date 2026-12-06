import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

private final class FixtureBundleToken {}

/// 3.0 upgrade, run on a real store written by the v2.12 code (tag
/// v2.12-before-3.0; Fixtures/v2.12-real.store), never on hand-copied models.
@MainActor
struct Release30MigrationTests {
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    /// A fresh copy of the real 2.12 store in its own folder.
    private func copyFixture() throws -> URL {
        let source = try #require(Bundle(for: FixtureBundleToken.self).url(forResource: "v2.12-real", withExtension: "store"))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Release30Migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    private func configuration(_ url: URL) -> ModelConfiguration {
        ModelConfiguration(schema: SchemaV3.schema, url: url, cloudKitDatabase: .none)
    }

    private func snapshotFolders(next url: URL) throws -> [URL] {
        let root = url.deletingLastPathComponent().appendingPathComponent(StoreSnapshot.folderName)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        // Snapshots are folders; the clearing marker is a file beside them.
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter(\.hasDirectoryPath)
    }

    @Test func realV212StoreIsRecognisedAsTheFrozenV1Schema() throws {
        let url = try copyFixture()
        #expect(try StoreUpgrader.version(of: url) == .v1)
    }

    @Test func upgradeKeepsEveryBalanceRecordAndReadsNewFieldsAsSGDSingapore() throws {
        let url = try copyFixture()
        let container = try StoreUpgrader.openContainer(configuration(url))
        let context = ModelContext(container)

        let calculation = try FinancialLedgerReader.load(in: container)
        #expect(calculation.balances[Self.id(1)] == 163_820)
        #expect(calculation.balances[Self.id(2)] == 10_000)
        #expect(calculation.balances[Self.id(3)] == -480) // pre-existing negative kept
        #expect(calculation.balances[Self.id(4)] == 0)
        #expect(calculation.excludedTransactionIDs.contains(Self.id(108)))

        let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
        let accounts = try context.fetch(FetchDescriptor<SGDAccount>())
        let entries = try context.fetch(FetchDescriptor<RawEntry>())
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>())
        let candidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>())
        #expect(transactions.count == 10 && accounts.count == 4 && entries.count == 4)
        #expect(groups.count == 2 && candidates.count == 3)
        #expect(try context.fetch(FetchDescriptor<Item>()).count == 1)

        #expect(transactions.allSatisfy { $0.currencyCode == "SGD" && $0.locationCode == "SG" })
        #expect(transactions.allSatisfy { $0.crossCurrencySlot == nil && $0.crossCurrencyFilledAt == nil })
        #expect(accounts.allSatisfy { $0.currencyCode == "SGD" && $0.groupID == $0.id && !$0.isDeleted })
        #expect(accounts.first { $0.id == Self.id(1) }?.primaryCurrencyCode == "SGD")
        #expect(accounts.first { $0.id == Self.id(2) }?.primaryCurrencyCode == nil)
        #expect(entries.allSatisfy { $0.locationCodeRaw == nil })
        #expect(candidates.allSatisfy { $0.currencyCodeRaw == nil })

        // Old meanings untouched: RMB payment, the unmigrated legacy row, stored prompts.
        let rmb = try #require(transactions.first { $0.id == Self.id(102) })
        #expect(rmb.paymentMethod == .rmb)
        #expect(try rmb.readFinancials().actualAmountCents == -800)
        #expect(transactions.first { $0.id == Self.id(109) }?.financialVersion == nil)
        #expect(candidates.contains { $0.ambiguities == ["请补充明确的实际个人收支 SGD 金额。"] })
        #expect(groups.first { $0.id == Self.id(302) }?.hasValidCompletionReceipt == true)

        #expect(try StoreUpgrader.version(of: url) == .v3)
        let snapshots = try snapshotFolders(next: url)
        #expect(snapshots.count == 1)
        #expect(FileManager.default.fileExists(atPath: snapshots[0].appendingPathComponent("default.store").path))
    }

    @Test func onlyASuccessful2xUpgradeAsksToClearOldRecords() throws {
        let url = try copyFixture()
        #expect(throws: StoreUpgradeError.verificationFailed) {
            _ = try StoreUpgrader.openContainer(configuration(url), now: .now) { $0.counts["Item"] = 9 }
        }
        #expect(!FileManager.default.fileExists(atPath: OldRecordsClearing.markerURL(for: url).path))
        let container = try StoreUpgrader.openContainer(configuration(url))
        #expect(OldRecordsClearing.isPending(container))

        let fresh = FileManager.default.temporaryDirectory
            .appendingPathComponent("Release30FreshClear-\(UUID().uuidString)/default.store")
        try FileManager.default.createDirectory(at: fresh.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(!OldRecordsClearing.isPending(try StoreUpgrader.openContainer(configuration(fresh))))
    }

    @Test func reopeningAnUpgradedStoreTakesNoSecondSnapshot() throws {
        let url = try copyFixture()
        _ = try StoreUpgrader.openContainer(configuration(url))
        _ = try StoreUpgrader.openContainer(configuration(url))
        #expect(try snapshotFolders(next: url).count == 1)
    }

    @Test func verificationDifferenceRestoresTheSnapshotAndAllowsALaterUpgrade() throws {
        let url = try copyFixture()
        #expect(throws: StoreUpgradeError.verificationFailed) {
            _ = try StoreUpgrader.openContainer(configuration(url), now: .now) { $0.balances[Self.id(1)] = 1 }
        }
        #expect(try StoreUpgrader.version(of: url) == .v1)
        let container = try StoreUpgrader.openContainer(configuration(url))
        #expect(try FinancialLedgerReader.load(in: container).balances[Self.id(1)] == 163_820)
        #expect(try snapshotFolders(next: url).count == 2)
    }

    @Test func inventoryOfTheSameStoreIsIdenticalThroughBothSchemas() throws {
        let url = try copyFixture()
        let v1Schema = Schema(versionedSchema: SchemaV1.self)
        let before = try StoreInventory.read(v1: ModelContainer(
            for: v1Schema, configurations: [ModelConfiguration(schema: v1Schema, url: url, allowsSave: false,
                                                               cloudKitDatabase: .none)]))
        let after = try StoreInventory.read(current: StoreUpgrader.openContainer(configuration(url)))
        #expect(before == after)
        #expect(before.counts["LedgerTransaction"] == 10)
        #expect(before.balances[Self.id(1)] == 163_820)
        #expect(!before.fingerprint.isEmpty)
    }

    @Test func unknownStoreVersionIsRefusedWithoutTouchingTheFile() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Release30Unknown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        // A pre-v1.6 (Stage 14) store: older than every 2.x release.
        let schema = Schema([Stage14StoredModels.LedgerTransaction.self])
        do {
            let container = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            context.insert(Stage14StoredModels.LedgerTransaction(
                transactionDate: .now, type: .personalExpense, transactionDescription: "旧",
                amountCents: 100, originalInput: "旧"))
            try context.save()
        }
        #expect(try StoreUpgrader.version(of: url) == .unknown)
        #expect(throws: StoreUpgradeError.unknownStoreVersion) {
            _ = try StoreUpgrader.openContainer(configuration(url))
        }
        // Still the untouched old store (SQLite may fold its journal into the
        // main file on read, so compare the data, not the bytes).
        #expect(try StoreUpgrader.version(of: url) == .unknown)
        let reopened = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none)])
        let rows = try ModelContext(reopened).fetch(FetchDescriptor<Stage14StoredModels.LedgerTransaction>())
        #expect(rows.map(\.transactionDescription) == ["旧"])
        #expect(try snapshotFolders(next: url).isEmpty)
    }

    @Test func freshInstallCreatesA3Point0Store() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Release30Fresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("default.store")
        _ = try StoreUpgrader.openContainer(configuration(url))
        #expect(try StoreUpgrader.version(of: url) == .v3)
        #expect(try snapshotFolders(next: url).isEmpty)
    }
}
