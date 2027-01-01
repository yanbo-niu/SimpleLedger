import Foundation
import SwiftData

/// A value boundary that survives deletion of the original. Candidate groups
/// and posted transactions each keep their own copy, so deleting the original
/// never loses provenance; their IDs/receipts stay separate from transaction IDs.
struct RawEntrySourceSnapshot: Equatable {
    let id: UUID
    let originalText: String
    let createdAt: Date
    /// 3.0: where the memo was saved (its default currency). nil: before 3.0,
    /// Singapore. Context only; not part of the source's identity.
    let location: String?
    /// 3.15, only while transcribing a note with replies: `originalText` is
    /// then the whole thread, and this is its first sentence.
    var firstText: String?
    var replies: [Reply] = []

    init(id: UUID, originalText: String, createdAt: Date, location: String? = nil) {
        self.id = id
        self.originalText = originalText
        self.createdAt = createdAt
        self.location = location
    }

    init(_ entry: RawEntry) {
        self.init(id: entry.id, originalText: entry.originalText, createdAt: entry.createdAt,
                  location: entry.locationCodeRaw)
    }

    /// The memo's location, or Singapore for memos saved before 3.0.
    var locationCode: String { location ?? LocationTable.legacyCode }

    /// Identity is the memo itself; a group stored before 3.0 has no location.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.originalText == rhs.originalText && lhs.createdAt == rhs.createdAt
    }
}

struct RawEntryTransactionReference: Identifiable, Equatable {
    let id: UUID
    let isPresent: Bool
}

enum RawEntryRelationshipError: Error, Equatable {
    case rawEntryNotFound
    case transactionNotFound
    case sourceConflict
    case persistenceFailed
}

/// Maintains provenance of ALREADY SAVED formal transactions. Never inserts a
/// transaction, changes processing/approval state, or recreates a missing row.
@MainActor
final class RawEntryRelationships {
    private let persist: (ModelContext) throws -> Void
    private var isLinking = false

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// Stage 12 linking API. The app itself links sources during candidate
    /// approval (CandidateReviewStore); this method is kept for its tests.
    @discardableResult
    func link(rawEntryID: UUID, transactionIDs: [UUID], in container: ModelContainer) throws -> Bool {
        guard !isLinking else { return false }
        isLinking = true
        defer { isLinking = false }
        let context = Self.context(in: container)
        do {
            let entries = try context.fetch(FetchDescriptor<RawEntry>())
            guard let entry = entries.first(where: { $0.id == rawEntryID }) else {
                throw RawEntryRelationshipError.rawEntryNotFound
            }
            let ids = Self.unique(transactionIDs)
            let source = RawEntrySourceSnapshot(entry)
            var transactions: [LedgerTransaction] = []
            for id in ids {
                guard let transaction = try Self.transaction(id, in: context) else {
                    throw RawEntryRelationshipError.transactionNotFound
                }
                try Self.validate(source, for: transaction, entries: entries)
                transactions.append(transaction)
            }
            // Validate the whole batch before making either side visible.
            let combinedIDs = Self.unique(entry.linkedTransactionIDs + ids)
            let changed = combinedIDs != entry.linkedTransactionIDs
                || transactions.contains { $0.rawEntrySource != source }
            guard changed else { return false }
            for transaction in transactions { transaction.preserveRawEntrySource(source) }
            entry.linkedTransactionIDs = combinedIDs
            entry.updatedAt = .now
            try persist(context)
            return true
        } catch {
            context.rollback()
            if let error = error as? RawEntryRelationshipError { throw error }
            throw RawEntryRelationshipError.persistenceFailed
        }
    }

    /// Read-only resolution explicitly represents deleted/missing transactions.
    /// After original deletion, surviving transactions still resolve through
    /// their source ID; source(for:in:) also supplies the original snapshot.
    static func transactions(for rawEntryID: UUID, in container: ModelContainer) throws -> [RawEntryTransactionReference] {
        let context = context(in: container)
        let entry = try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == rawEntryID }
        let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
        let ids = unique((entry?.linkedTransactionIDs ?? [])
            + transactions.filter { $0.sourceRawEntryID == rawEntryID }.map(\.id).sorted { $0.uuidString < $1.uuidString })
        let existing = Set(transactions.map(\.id))
        return ids.map { RawEntryTransactionReference(id: $0, isPresent: existing.contains($0)) }
    }

    static func source(for transactionID: UUID, in container: ModelContainer) throws -> RawEntrySourceSnapshot? {
        let context = context(in: container)
        guard let transaction = try transaction(transactionID, in: context) else { return nil }
        if let source = transaction.rawEntrySource { return source }
        let entries = try context.fetch(FetchDescriptor<RawEntry>())
        let claimants = entries.filter { $0.linkedTransactionIDs.contains(transactionID) }
        guard claimants.count <= 1 else { throw RawEntryRelationshipError.sourceConflict }
        guard let entry = claimants.first else { return nil }
        let source = RawEntrySourceSnapshot(entry)
        try validate(source, for: transaction, entries: entries)
        return source
    }

    /// Runs in the deleter's isolated context, so legacy backfill and deletion
    /// succeed or roll back together. Missing transactions need no dereference.
    static func preserveSourcesBeforeDeleting(_ selected: [RawEntry], in context: ModelContext) throws {
        let entries = try context.fetch(FetchDescriptor<RawEntry>())
        let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
        var updates: [(LedgerTransaction, RawEntrySourceSnapshot)] = []
        for entry in selected {
            let source = RawEntrySourceSnapshot(entry)
            for transaction in transactions where entry.linkedTransactionIDs.contains(transaction.id)
                || transaction.sourceRawEntryID == entry.id {
                try validate(source, for: transaction, entries: entries)
                updates.append((transaction, source))
            }
        }
        for (transaction, source) in updates where transaction.rawEntrySource != source {
            transaction.preserveRawEntrySource(source)
        }
    }

    private static func validate(_ source: RawEntrySourceSnapshot, for transaction: LedgerTransaction, entries: [RawEntry]) throws {
        guard transaction.sourceRawEntryID == nil || transaction.sourceRawEntryID == source.id,
              transaction.sourceRawEntryText == nil || transaction.sourceRawEntryText == source.originalText,
              transaction.sourceRawEntryCreatedAt == nil || transaction.sourceRawEntryCreatedAt == source.createdAt,
              !entries.contains(where: { $0.id != source.id && $0.linkedTransactionIDs.contains(transaction.id) }) else {
            throw RawEntryRelationshipError.sourceConflict
        }
    }

    private static func context(in container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private static func transaction(_ id: UUID, in context: ModelContext) throws -> LedgerTransaction? {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func unique(_ ids: [UUID]) -> [UUID] {
        var seen: Set<UUID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
