import Foundation
import SwiftData

/// 3.0 提示词 1.0 schema (2026-12-06, 用户确认): the six current models. Its only
/// change over SchemaV2 is the additive optional
/// `PendingTransactionCandidate.secondCurrencyCodeRaw` (an AI exchange
/// candidate's receiving currency), so V2 → V3 is Apple's lightweight
/// migration and no stored value is rewritten.
enum SchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
         PendingCandidateGroup.self, PendingTransactionCandidate.self]
    }

    /// The schema every container of the app uses.
    static var schema: Schema { Schema(versionedSchema: SchemaV3.self) }
}

enum LedgerMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self] }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
         .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self)]
    }
}
