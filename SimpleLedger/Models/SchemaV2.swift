import Foundation
import SwiftData

/// The exact stored schema of the 3.0 Beta before 提示词 1.0 (2026-11-19 to
/// 2026-12-06, commit 85b916a). FROZEN: never edit these classes. They exist
/// only so the app can recognise, read and migrate such a store; the app itself
/// uses the current models (SchemaV3). Every 3.0 column is an additive
/// optional over SchemaV1, so V1 → V2 is Apple's lightweight migration.
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
         PendingCandidateGroup.self, PendingTransactionCandidate.self]
    }

    @Model
    final class Item {
        var timestamp: Date
        init() { timestamp = .distantPast }
    }

    @Model
    final class LedgerTransaction {
        @Attribute(.unique) var id: UUID
        var storedTransactionDate: Date
        var type: TransactionType
        var category: TransactionCategory?
        var transactionDescription: String
        var merchantOrLocation: String?
        var amountCents: Int64
        var actualAmountCents: Int64?
        var movement1AccountID: UUID?
        var movement1DeltaCents: Int64?
        var movement2AccountID: UUID?
        var movement2DeltaCents: Int64?
        var paymentMethodRawValue: String?
        var financialStateRawValue: String?
        var financialVersion: Int?
        var financialReviewReason: String?
        var currencyCodeRaw: String?
        var locationCodeRaw: String?
        var crossCurrencySlot: Int?
        var crossCurrencyFilledAt: Date?
        var importBatchID: UUID?
        var sourceAccountID: UUID?
        var destinationAccountID: UUID?
        var notes: String?
        var originalInput: String
        var sourceRawEntryID: UUID?
        var sourceRawEntryText: String?
        var sourceRawEntryCreatedAt: Date?
        var aiProcessingStatus: AIProcessingStatus
        var reviewStatus: ReviewStatus
        var settlementStatus: SettlementStatus?
        var createdAt: Date
        var modifiedAt: Date

        init() {
            id = UUID(); storedTransactionDate = .distantPast; type = .personalExpense
            transactionDescription = ""; amountCents = 0; originalInput = ""
            aiProcessingStatus = .notRequested; reviewStatus = .notRequired
            createdAt = .distantPast; modifiedAt = .distantPast
        }
    }

    @Model
    final class RawEntry {
        @Attribute(.unique) var id: UUID
        var originalText: String
        var createdAt: Date
        var status: RawEntryStatus
        var linkedTransactionIDs: [UUID]
        var errorMessage: String?
        var updatedAt: Date
        var transcriptionAttemptID: UUID?
        var locationCodeRaw: String?

        init() {
            id = UUID(); originalText = ""; createdAt = .distantPast; status = .notTranscribed
            linkedTransactionIDs = []; updatedAt = .distantPast
        }
    }

    @Model
    final class SGDAccount {
        @Attribute(.unique) var id: UUID
        var name: String
        var type: SGDAccountType
        var aliases: [String]
        var initialBalanceCents: Int64
        var currencyCodeRaw: String?
        var accountGroupID: UUID?
        var primaryCurrencyCodeRaw: String?
        var deletedAt: Date?

        init() { id = UUID(); name = ""; type = .bank; aliases = []; initialBalanceCents = 0 }
    }

    @Model
    final class PendingCandidateGroup {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var sourceRawEntryID: UUID
        var originalText: String
        var sourceCreatedAt: Date
        var formatVersion: Int
        var stateRaw: String
        var validationStatusRaw: String
        var ambiguities: [String]
        var candidateIDs: [UUID]
        var createdAt: Date
        var updatedAt: Date
        var revision: Int?
        var approvalID: UUID?
        var approvedAt: Date?
        var approvedCandidateIDs: [UUID]?
        var postedTransactionIDs: [UUID]?
        var resolvedAmbiguities: [String]?
        var locationCodeRaw: String?

        init() {
            id = UUID(); sourceRawEntryID = UUID(); originalText = ""; sourceCreatedAt = .distantPast
            formatVersion = 1; stateRaw = ""; validationStatusRaw = ""; ambiguities = []
            candidateIDs = []; createdAt = .distantPast; updatedAt = .distantPast
        }
    }

    @Model
    final class PendingTransactionCandidate {
        @Attribute(.unique) var id: UUID
        var groupID: UUID
        var sourceRawEntryID: UUID
        var position: Int
        var formatVersion: Int
        var transactionDate: Date?
        var typeRaw: String?
        var categoryRaw: String?
        var transactionDescription: String
        var actualAmountCents: Int64?
        var amountBasisRaw: String
        var paymentMethodRaw: String?
        var movementCount: Int
        var firstAccountID: UUID?
        var firstDeltaCents: Int64?
        var secondAccountID: UUID?
        var secondDeltaCents: Int64?
        var merchantOrLocation: String?
        var notes: String?
        var sourceExcerpt: String
        var ambiguities: [String]
        var validationStatusRaw: String
        var resolvedAmbiguities: [String]?
        var originalPaymentSelection: String?
        var paymentPreferenceData: Data?
        var currencyCodeRaw: String?

        init() {
            id = UUID(); groupID = UUID(); sourceRawEntryID = UUID(); position = 0; formatVersion = 1
            transactionDescription = ""; amountBasisRaw = ""; movementCount = 0; sourceExcerpt = ""
            ambiguities = []; validationStatusRaw = ""
        }
    }
}
