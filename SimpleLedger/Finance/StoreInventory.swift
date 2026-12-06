import CryptoKit
import Foundation
import SwiftData

/// What the 3.0 upgrade compares before and after migrating (迁移前后核对):
/// row counts, every pre-3.0 stored value of every row, and each account's
/// balance (opening amount plus approved movements). Only pre-3.0 fields are
/// read, in the same order from the V1 and V2 models, so an unchanged store
/// produces an identical inventory. Reads only; never saves.
struct StoreInventory: Equatable {
    var counts: [String: Int] = [:]
    var fingerprint = ""
    /// nil: the balance overflows Int64 (compared like any other value).
    var balances: [UUID: Int64?] = [:]

    static func read(v1 container: ModelContainer) throws -> StoreInventory {
        let context = ModelContext(container)
        var builder = Builder()
        for row in try context.fetch(FetchDescriptor<SchemaV1.Item>()) {
            builder.add("Item", key: Self.field(row.timestamp), [Self.field(row.timestamp)])
        }
        for row in try context.fetch(FetchDescriptor<SchemaV1.SGDAccount>()) {
            builder.add("SGDAccount", key: row.id.uuidString,
                        Self.account(id: row.id, name: row.name, type: row.type, aliases: row.aliases,
                                     initial: row.initialBalanceCents))
            builder.opening(row.id, row.initialBalanceCents)
        }
        for row in try context.fetch(FetchDescriptor<SchemaV1.LedgerTransaction>()) {
            let values = TransactionValues(
                id: row.id, date: row.storedTransactionDate, type: row.type, category: row.category,
                description: row.transactionDescription, merchant: row.merchantOrLocation,
                amount: row.amountCents, actual: row.actualAmountCents,
                m1: row.movement1AccountID, d1: row.movement1DeltaCents,
                m2: row.movement2AccountID, d2: row.movement2DeltaCents,
                payment: row.paymentMethodRawValue, state: row.financialStateRawValue,
                version: row.financialVersion, reason: row.financialReviewReason,
                source: row.sourceAccountID, destination: row.destinationAccountID, notes: row.notes,
                input: row.originalInput, rawID: row.sourceRawEntryID, rawText: row.sourceRawEntryText,
                rawCreated: row.sourceRawEntryCreatedAt, ai: row.aiProcessingStatus,
                review: row.reviewStatus, settlement: row.settlementStatus,
                created: row.createdAt, modified: row.modifiedAt)
            builder.transaction(values)
        }
        for row in try context.fetch(FetchDescriptor<SchemaV1.RawEntry>()) {
            builder.add("RawEntry", key: row.id.uuidString, [
                Self.field(row.id), row.originalText, Self.field(row.createdAt), row.status.rawValue,
                Self.field(row.linkedTransactionIDs), Self.field(row.errorMessage), Self.field(row.updatedAt),
                Self.field(row.transcriptionAttemptID)])
        }
        for row in try context.fetch(FetchDescriptor<SchemaV1.PendingCandidateGroup>()) {
            builder.add("PendingCandidateGroup", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.sourceRawEntryID), row.originalText,
                Self.field(row.sourceCreatedAt), String(row.formatVersion), row.stateRaw,
                row.validationStatusRaw, Self.field(row.ambiguities), Self.field(row.candidateIDs),
                Self.field(row.createdAt), Self.field(row.updatedAt), Self.field(row.revision),
                Self.field(row.approvalID), Self.field(row.approvedAt), Self.field(row.approvedCandidateIDs),
                Self.field(row.postedTransactionIDs), Self.field(row.resolvedAmbiguities)])
        }
        for row in try context.fetch(FetchDescriptor<SchemaV1.PendingTransactionCandidate>()) {
            builder.add("PendingTransactionCandidate", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.groupID), Self.field(row.sourceRawEntryID),
                String(row.position), String(row.formatVersion), Self.field(row.transactionDate),
                Self.field(row.typeRaw), Self.field(row.categoryRaw), row.transactionDescription,
                Self.field(row.actualAmountCents), row.amountBasisRaw, Self.field(row.paymentMethodRaw),
                String(row.movementCount), Self.field(row.firstAccountID), Self.field(row.firstDeltaCents),
                Self.field(row.secondAccountID), Self.field(row.secondDeltaCents),
                Self.field(row.merchantOrLocation), Self.field(row.notes), row.sourceExcerpt,
                Self.field(row.ambiguities), row.validationStatusRaw, Self.field(row.resolvedAmbiguities),
                Self.field(row.originalPaymentSelection), Self.field(row.paymentPreferenceData)])
        }
        return builder.finish()
    }

    /// A 3.0 Beta store, read with the frozen V2 models: every stored value.
    static func read(v2 container: ModelContainer, includes30Columns: Bool = true) throws -> StoreInventory {
        let context = ModelContext(container)
        var builder = Builder()
        for row in try context.fetch(FetchDescriptor<SchemaV2.Item>()) {
            builder.add("Item", key: Self.field(row.timestamp), [Self.field(row.timestamp)])
        }
        for row in try context.fetch(FetchDescriptor<SchemaV2.SGDAccount>()) {
            builder.add("SGDAccount", key: row.id.uuidString,
                        Self.account(id: row.id, name: row.name, type: row.type, aliases: row.aliases,
                                     initial: row.initialBalanceCents)
                        + (includes30Columns ? [Self.field(row.currencyCodeRaw), Self.field(row.accountGroupID),
                                   Self.field(row.primaryCurrencyCodeRaw), Self.field(row.deletedAt)] : []))
            builder.opening(row.id, row.initialBalanceCents)
        }
        for row in try context.fetch(FetchDescriptor<SchemaV2.LedgerTransaction>()) {
            let values = TransactionValues(
                id: row.id, date: row.storedTransactionDate, type: row.type, category: row.category,
                description: row.transactionDescription, merchant: row.merchantOrLocation,
                amount: row.amountCents, actual: row.actualAmountCents,
                m1: row.movement1AccountID, d1: row.movement1DeltaCents,
                m2: row.movement2AccountID, d2: row.movement2DeltaCents,
                payment: row.paymentMethodRawValue, state: row.financialStateRawValue,
                version: row.financialVersion, reason: row.financialReviewReason,
                source: row.sourceAccountID, destination: row.destinationAccountID, notes: row.notes,
                input: row.originalInput, rawID: row.sourceRawEntryID, rawText: row.sourceRawEntryText,
                rawCreated: row.sourceRawEntryCreatedAt, ai: row.aiProcessingStatus,
                review: row.reviewStatus, settlement: row.settlementStatus,
                created: row.createdAt, modified: row.modifiedAt)
            builder.transaction(values, extra: includes30Columns ? [
                Self.field(row.currencyCodeRaw), Self.field(row.locationCodeRaw), Self.field(row.crossCurrencySlot),
                Self.field(row.crossCurrencyFilledAt), Self.field(row.importBatchID)] : [])
        }
        for row in try context.fetch(FetchDescriptor<SchemaV2.RawEntry>()) {
            builder.add("RawEntry", key: row.id.uuidString, [
                Self.field(row.id), row.originalText, Self.field(row.createdAt), row.status.rawValue,
                Self.field(row.linkedTransactionIDs), Self.field(row.errorMessage), Self.field(row.updatedAt),
                Self.field(row.transcriptionAttemptID)] + (includes30Columns ? [Self.field(row.locationCodeRaw)] : []))
        }
        for row in try context.fetch(FetchDescriptor<SchemaV2.PendingCandidateGroup>()) {
            builder.add("PendingCandidateGroup", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.sourceRawEntryID), row.originalText,
                Self.field(row.sourceCreatedAt), String(row.formatVersion), row.stateRaw,
                row.validationStatusRaw, Self.field(row.ambiguities), Self.field(row.candidateIDs),
                Self.field(row.createdAt), Self.field(row.updatedAt), Self.field(row.revision),
                Self.field(row.approvalID), Self.field(row.approvedAt), Self.field(row.approvedCandidateIDs),
                Self.field(row.postedTransactionIDs), Self.field(row.resolvedAmbiguities)]
                + (includes30Columns ? [Self.field(row.locationCodeRaw)] : []))
        }
        for row in try context.fetch(FetchDescriptor<SchemaV2.PendingTransactionCandidate>()) {
            builder.add("PendingTransactionCandidate", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.groupID), Self.field(row.sourceRawEntryID),
                String(row.position), String(row.formatVersion), Self.field(row.transactionDate),
                Self.field(row.typeRaw), Self.field(row.categoryRaw), row.transactionDescription,
                Self.field(row.actualAmountCents), row.amountBasisRaw, Self.field(row.paymentMethodRaw),
                String(row.movementCount), Self.field(row.firstAccountID), Self.field(row.firstDeltaCents),
                Self.field(row.secondAccountID), Self.field(row.secondDeltaCents),
                Self.field(row.merchantOrLocation), Self.field(row.notes), row.sourceExcerpt,
                Self.field(row.ambiguities), row.validationStatusRaw, Self.field(row.resolvedAmbiguities),
                Self.field(row.originalPaymentSelection), Self.field(row.paymentPreferenceData)]
                + (includes30Columns ? [Self.field(row.currencyCodeRaw)] : []))
        }
        return builder.finish()
    }

    /// The current models (V3). `includes30Columns` adds every 3.0 column, for
    /// the 3.0 Beta (V2) → V3 check; the 2.x check compares pre-3.0 fields only.
    static func read(current container: ModelContainer, includes30Columns: Bool = false) throws -> StoreInventory {
        let context = ModelContext(container)
        var builder = Builder()
        for row in try context.fetch(FetchDescriptor<Item>()) {
            builder.add("Item", key: Self.field(row.timestamp), [Self.field(row.timestamp)])
        }
        for row in try context.fetch(FetchDescriptor<SGDAccount>()) {
            builder.add("SGDAccount", key: row.id.uuidString,
                        Self.account(id: row.id, name: row.name, type: row.type, aliases: row.aliases,
                                     initial: row.initialBalanceCents)
                        + (includes30Columns ? [Self.field(row.currencyCodeRaw), Self.field(row.accountGroupID),
                                   Self.field(row.primaryCurrencyCodeRaw), Self.field(row.deletedAt)] : []))
            builder.opening(row.id, row.initialBalanceCents)
        }
        for row in try context.fetch(FetchDescriptor<LedgerTransaction>()) {
            let values = TransactionValues(
                id: row.id, date: row.transactionDate, type: row.type, category: row.category,
                description: row.transactionDescription, merchant: row.merchantOrLocation,
                amount: row.amountCents, actual: row.actualAmountCents,
                m1: row.movement1AccountID, d1: row.movement1DeltaCents,
                m2: row.movement2AccountID, d2: row.movement2DeltaCents,
                payment: row.paymentMethodRawValue, state: row.financialStateRawValue,
                version: row.financialVersion, reason: row.financialReviewReason,
                source: row.sourceAccountID, destination: row.destinationAccountID, notes: row.notes,
                input: row.originalInput, rawID: row.sourceRawEntryID, rawText: row.sourceRawEntryText,
                rawCreated: row.sourceRawEntryCreatedAt, ai: row.aiProcessingStatus,
                review: row.reviewStatus, settlement: row.settlementStatus,
                created: row.createdAt, modified: row.modifiedAt)
            builder.transaction(values, extra: includes30Columns ? [
                Self.field(row.currencyCodeRaw), Self.field(row.locationCodeRaw), Self.field(row.crossCurrencySlot),
                Self.field(row.crossCurrencyFilledAt), Self.field(row.importBatchID)] : [])
        }
        for row in try context.fetch(FetchDescriptor<RawEntry>()) {
            builder.add("RawEntry", key: row.id.uuidString, [
                Self.field(row.id), row.originalText, Self.field(row.createdAt), row.status.rawValue,
                Self.field(row.linkedTransactionIDs), Self.field(row.errorMessage), Self.field(row.updatedAt),
                Self.field(row.transcriptionAttemptID)] + (includes30Columns ? [Self.field(row.locationCodeRaw)] : []))
        }
        for row in try context.fetch(FetchDescriptor<PendingCandidateGroup>()) {
            builder.add("PendingCandidateGroup", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.sourceRawEntryID), row.originalText,
                Self.field(row.sourceCreatedAt), String(row.formatVersion), row.stateRaw,
                row.validationStatusRaw, Self.field(row.ambiguities), Self.field(row.candidateIDs),
                Self.field(row.createdAt), Self.field(row.updatedAt), Self.field(row.revision),
                Self.field(row.approvalID), Self.field(row.approvedAt), Self.field(row.approvedCandidateIDs),
                Self.field(row.postedTransactionIDs), Self.field(row.resolvedAmbiguities)]
                + (includes30Columns ? [Self.field(row.locationCodeRaw)] : []))
        }
        for row in try context.fetch(FetchDescriptor<PendingTransactionCandidate>()) {
            builder.add("PendingTransactionCandidate", key: row.id.uuidString, [
                Self.field(row.id), Self.field(row.groupID), Self.field(row.sourceRawEntryID),
                String(row.position), String(row.formatVersion), Self.field(row.transactionDate),
                Self.field(row.typeRaw), Self.field(row.categoryRaw), row.transactionDescription,
                Self.field(row.actualAmountCents), row.amountBasisRaw, Self.field(row.paymentMethodRaw),
                String(row.movementCount), Self.field(row.firstAccountID), Self.field(row.firstDeltaCents),
                Self.field(row.secondAccountID), Self.field(row.secondDeltaCents),
                Self.field(row.merchantOrLocation), Self.field(row.notes), row.sourceExcerpt,
                Self.field(row.ambiguities), row.validationStatusRaw, Self.field(row.resolvedAmbiguities),
                Self.field(row.originalPaymentSelection), Self.field(row.paymentPreferenceData)]
                + (includes30Columns ? [Self.field(row.currencyCodeRaw)] : []))
        }
        return builder.finish()
    }

    // MARK: - Shared encoding (identical for V1 and V2)

    fileprivate struct TransactionValues {
        let id: UUID, date: Date, type: TransactionType, category: TransactionCategory?
        let description: String, merchant: String?, amount: Int64, actual: Int64?
        let m1: UUID?, d1: Int64?, m2: UUID?, d2: Int64?
        let payment: String?, state: String?, version: Int?, reason: String?
        let source: UUID?, destination: UUID?, notes: String?, input: String
        let rawID: UUID?, rawText: String?, rawCreated: Date?
        let ai: AIProcessingStatus, review: ReviewStatus, settlement: SettlementStatus?
        let created: Date, modified: Date

        var fields: [String] {
            [field(id), field(date), type.rawValue, field(category?.rawValue), description, field(merchant),
             String(amount), field(actual), field(m1), field(d1), field(m2), field(d2), field(payment),
             field(state), field(version), field(reason), field(source), field(destination), field(notes),
             input, field(rawID), field(rawText), field(rawCreated), ai.rawValue, review.rawValue,
             field(settlement?.rawValue), field(created), field(modified)]
        }

        /// The approval rule of FinancialLedgerReader.isApproved, on raw values.
        var isApproved: Bool {
            version == 1 && state == FinancialState.approved.rawValue
                && (review == .notRequired || review == .approved)
                && (ai == .notRequested || ai == .succeeded)
        }

        private func field(_ value: (some CustomStringConvertible)?) -> String { StoreInventory.field(value) }
        private func field(_ value: Date?) -> String { StoreInventory.field(value) }
    }

    fileprivate struct Builder {
        var rows: [String: [(String, String)]] = [:]
        var changes: [UUID: [Int64]] = [:]

        mutating func add(_ entity: String, key: String, _ fields: [String]) {
            rows[entity, default: []].append((key, fields.joined(separator: "\u{1F}")))
        }

        mutating func opening(_ id: UUID, _ amount: Int64) {
            changes[id, default: []].append(amount)
        }

        mutating func transaction(_ values: TransactionValues, extra: [String] = []) {
            add("LedgerTransaction", key: values.id.uuidString, values.fields + extra)
            guard values.isApproved else { return }
            for (id, delta) in [(values.m1, values.d1), (values.m2, values.d2)] {
                if let id, let delta { changes[id, default: []].append(delta) }
            }
        }

        func finish() -> StoreInventory {
            var inventory = StoreInventory()
            var hasher = SHA256()
            for entity in rows.keys.sorted() {
                let sorted = rows[entity]!.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
                inventory.counts[entity] = sorted.count
                hasher.update(data: Data(entity.utf8))
                for (_, line) in sorted { hasher.update(data: Data((line + "\u{1E}").utf8)) }
            }
            inventory.fingerprint = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            inventory.balances = changes.mapValues { try? FinancialEngine.checkedSum($0) }
            return inventory
        }
    }

    private static func account(id: UUID, name: String, type: SGDAccountType, aliases: [String],
                                initial: Int64) -> [String] {
        [field(id), name, type.rawValue, field(aliases), String(initial)]
    }

    fileprivate static func field(_ value: (some CustomStringConvertible)?) -> String {
        value.map { "=" + $0.description } ?? "∅"
    }

    fileprivate static func field(_ value: Date?) -> String {
        value.map { "=" + String($0.timeIntervalSinceReferenceDate.bitPattern) } ?? "∅"
    }

    fileprivate static func field(_ value: Date) -> String { field(Optional(value)) }

    fileprivate static func field(_ value: [String]?) -> String {
        value.map { "=" + $0.map { "\($0.utf8.count):\($0)" }.joined() } ?? "∅"
    }

    fileprivate static func field(_ value: [UUID]?) -> String {
        value.map { "=" + $0.map(\.uuidString).joined(separator: ",") } ?? "∅"
    }

    fileprivate static func field(_ value: Data?) -> String {
        value.map { "=" + $0.base64EncodedString() } ?? "∅"
    }
}
