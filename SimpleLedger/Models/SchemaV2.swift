import Foundation
import SwiftData

/// 3.0 schema: the six current models. Every 3.0 column is an additive
/// optional (nil keeps the pre-3.0 meaning), so V1 → V2 is Apple's
/// lightweight migration and no stored value is rewritten.
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
         PendingCandidateGroup.self, PendingTransactionCandidate.self]
    }

    /// The schema every container of the app uses.
    static var schema: Schema { Schema(versionedSchema: SchemaV2.self) }
}

enum LedgerMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}
