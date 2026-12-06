import Foundation
import Observation
import SwiftData

/// The confirmation owns a fixed UUID/status snapshot, never a row index or tab query.
struct RawEntryDeletionRequest: Identifiable {
    let id = UUID()
    let statusesByID: [UUID: RawEntryStatus]

    init(records: [RawEntryHistoryRecord], selectedIDs: Set<UUID>) {
        statusesByID = Dictionary(
            records.filter { selectedIDs.contains($0.id) }.map { ($0.id, $0.status) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var count: Int { statusesByID.count }
}

/// Ephemeral selection belongs to the current visible list only.
struct RawEntryHistorySelection {
    var selectedIDs: Set<UUID> = []
    private(set) var isSelecting = false

    mutating func begin() {
        selectedIDs.removeAll()
        isSelecting = true
    }

    mutating func cancel() {
        selectedIDs.removeAll()
        isSelecting = false
    }

    mutating func reconcile(visibleIDs: Set<UUID>) {
        selectedIDs.formIntersection(visibleIDs)
    }
}

enum RawEntryDeletionError: LocalizedError, Equatable {
    case selectionChanged
    case sourceConflict
    case candidateProtected
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .selectionChanged: String(localized: "所选记录已发生变化，请重新选择后删除。")
        case .sourceConflict: String(localized: "原文与账本的来源关联存在冲突，尚未删除任何记录。请先核对关联。")
        case .candidateProtected: String(localized: "所选原文正在转录或仍有待确认候选，尚未删除任何记录。请先处理候选或停止转录。")
        case .persistenceFailed: String(localized: "删除失败，请重试。原始记录将按本机保存的数据重新显示。")
        }
    }
}

/// One isolated, atomic save deletes only explicitly confirmed RawEntry UUIDs.
@MainActor
@Observable
final class RawEntryBatchDeleter {
    private(set) var isDeleting = false
    private var lastCompletedRequestID: UUID?
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func delete(_ request: RawEntryDeletionRequest, in container: ModelContainer) throws -> Bool {
        guard !isDeleting, request.count > 0, request.id != lastCompletedRequestID else { return false }
        isDeleting = true
        defer { isDeleting = false }

        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var entries: [RawEntry] = []
            for (id, expectedStatus) in request.statusesByID {
                var descriptor = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id })
                descriptor.includePendingChanges = false
                descriptor.fetchLimit = 1
                guard let entry = try context.fetch(descriptor).first,
                      entry.status == expectedStatus else {
                    throw RawEntryDeletionError.selectionChanged
                }
                var groups = FetchDescriptor<PendingCandidateGroup>(
                    predicate: #Predicate { $0.sourceRawEntryID == id })
                groups.includePendingChanges = false
                guard entry.status != .processing, entry.transcriptionAttemptID == nil else {
                    throw RawEntryDeletionError.candidateProtected
                }
                let sourceGroups = try context.fetch(groups)
                guard sourceGroups.count <= 1 else { throw RawEntryDeletionError.candidateProtected }
                var sourceCandidates = FetchDescriptor<PendingTransactionCandidate>(
                    predicate: #Predicate { $0.sourceRawEntryID == id })
                sourceCandidates.includePendingChanges = false
                guard try context.fetch(sourceCandidates).allSatisfy({ row in
                    sourceGroups.contains { $0.id == row.groupID }
                }) else { throw RawEntryDeletionError.candidateProtected }
                for group in sourceGroups {
                    guard group.hasValidCompletionReceipt,
                          group.source == RawEntrySourceSnapshot(entry) else {
                        throw RawEntryDeletionError.candidateProtected
                    }
                    let groupID = group.id
                    var candidates = FetchDescriptor<PendingTransactionCandidate>(
                        predicate: #Predicate { $0.groupID == groupID })
                    candidates.includePendingChanges = false
                    guard (try? PendingCandidateReader.snapshot(group, candidates: context.fetch(candidates))) != nil else {
                        throw RawEntryDeletionError.candidateProtected
                    }
                }
                // Completed groups, candidate snapshots and durable receipts
                // remain stored; only the explicitly selected original is deleted.
                entries.append(entry)
            }
            // Check the entire snapshot before scheduling any deletions.
            try RawEntryRelationships.preserveSourcesBeforeDeleting(entries, in: context)
            for entry in entries { context.delete(entry) }
            try persist(context)
            lastCompletedRequestID = request.id
            return true
        } catch {
            context.rollback()
            if error as? RawEntryRelationshipError == .sourceConflict {
                throw RawEntryDeletionError.sourceConflict
            }
            if let deletionError = error as? RawEntryDeletionError { throw deletionError }
            throw RawEntryDeletionError.persistenceFailed
        }
    }
}
