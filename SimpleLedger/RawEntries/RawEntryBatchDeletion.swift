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
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .selectionChanged: "所选记录已发生变化，请重新选择后删除。"
        case .sourceConflict: "原文与账本的来源关联存在冲突，尚未删除任何记录。请先核对关联。"
        case .persistenceFailed: "删除失败，请重试。原始记录将按本机保存的数据重新显示。"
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
