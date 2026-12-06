import CoreData
import Foundation
import SwiftData

enum StoreUpgradeError: Error, Equatable {
    /// The store matches no known schema (2.x, 3.0 Beta, 3.0 提示词 1.0); nothing was touched.
    case unknownStoreVersion
    /// The before/after inventory differed; the snapshot was put back.
    case verificationFailed
}

/// Opens the app's store, upgrading a 2.x store to the 3.0 schema safely
/// (PLAN_3.0_DATA_MIGRATION.md §5):
/// 1. read the store file's version without opening it;
/// 2. 3.0 already → open; 2.x → snapshot, inventory with the 2.x models
///    (read-only), migrate in place with Apple's versioned migration, inventory
///    again; any difference → release, put the snapshot back, throw;
/// 3. any other version → throw without touching the store.
/// A successful 2.x upgrade also marks the one-time old-records clearing
/// (OldRecordsClearing) as pending; it runs only after the user confirms.
/// 提示词 1.0 (2026-12-06): a 3.0 Beta store (V2) gets the same treatment to
/// V3 — snapshot, inventory of every stored value including the 3.0 columns,
/// lightweight migration, inventory again, snapshot back on any difference.
/// It does not mark the old-records clearing.
enum StoreUpgrader {
    enum StoreVersion: Equatable { case none, v1, v2, v3, unknown }

    static func openContainer(_ configuration: ModelConfiguration, now: Date = .now) throws -> ModelContainer {
        try openContainer(configuration, now: now, tamper: nil)
    }

    /// `tamper` lets tests simulate a verification difference.
    static func openContainer(_ configuration: ModelConfiguration, now: Date,
                              tamper: ((inout StoreInventory) -> Void)?) throws -> ModelContainer {
        if !configuration.isStoredInMemoryOnly {
            let url = configuration.url
            switch try version(of: url) {
            case .none, .v3: break
            case .unknown: throw StoreUpgradeError.unknownStoreVersion
            case .v1: try upgrade(url, now: now, tamper: tamper)
            case .v2: try upgradeFromV2(url, now: now, tamper: tamper)
            }
        }
        return try ModelContainer(for: SchemaV3.schema, migrationPlan: LedgerMigrationPlan.self,
                                  configurations: [configuration])
    }

    static func version(of url: URL) throws -> StoreVersion {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        if model(SchemaV3.models).isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) { return .v3 }
        if model(SchemaV2.models).isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) { return .v2 }
        if model(SchemaV1.models).isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) { return .v1 }
        return .unknown
    }

    private static func model(_ types: [any PersistentModel.Type]) -> NSManagedObjectModel {
        NSManagedObjectModel.makeManagedObjectModel(for: types) ?? NSManagedObjectModel()
    }

    private static func upgrade(_ url: URL, now: Date, tamper: ((inout StoreInventory) -> Void)?) throws {
        let snapshot = try StoreSnapshot.take(of: url, label: "before-3.0", now: now)
        let before = try autoreleasepool { try inventoryV1(url) }
        var after: StoreInventory
        do {
            after = try autoreleasepool { try inventoryCurrent(url, includes30Columns: false) }
        } catch {
            try snapshot.restore(to: url)
            throw error
        }
        tamper?(&after)
        guard before == after else {
            try snapshot.restore(to: url)
            throw StoreUpgradeError.verificationFailed
        }
        // 3.0 starts from blank records: ask the user once, in the app, before
        // clearing old transactions. If the marker cannot be written the old
        // records simply stay (the safe direction).
        try? OldRecordsClearing.markPending(for: url)
    }

    private static func inventoryV1(_ url: URL) throws -> StoreInventory {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return try StoreInventory.read(v1: container)
    }

    private static func upgradeFromV2(_ url: URL, now: Date, tamper: ((inout StoreInventory) -> Void)?) throws {
        let snapshot = try StoreSnapshot.take(of: url, label: "before-schema-v3", now: now)
        let before = try autoreleasepool { try inventoryV2(url) }
        var after: StoreInventory
        do {
            after = try autoreleasepool { try inventoryCurrent(url, includes30Columns: true) }
        } catch {
            try snapshot.restore(to: url)
            throw error
        }
        tamper?(&after)
        guard before == after else {
            try snapshot.restore(to: url)
            throw StoreUpgradeError.verificationFailed
        }
    }

    private static func inventoryV2(_ url: URL) throws -> StoreInventory {
        let schema = Schema(versionedSchema: SchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return try StoreInventory.read(v2: container)
    }

    private static func inventoryCurrent(_ url: URL, includes30Columns: Bool) throws -> StoreInventory {
        let configuration = ModelConfiguration(schema: SchemaV3.schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: SchemaV3.schema, migrationPlan: LedgerMigrationPlan.self,
                                           configurations: [configuration])
        return try StoreInventory.read(current: container, includes30Columns: includes30Columns)
    }
}
