import Foundation
import Observation
import SwiftData

/// After a force quit cancelled system requests, offers to continue the
/// unfinished entries. Only a tap on “继续转录” sends anything.
@MainActor
@Observable
final class TranscriptionResumePrompt {
    static let shared = TranscriptionResumePrompt()

    private(set) var pendingIDs: [UUID] = []
    private var dismissed: Set<UUID> = []

    func check(in container: ModelContainer) async {
        await RawEntryTranscriber.refreshLiveBackgroundTokens()
        _ = try? RawEntryTranscriber.recoverInterrupted(in: container)
        TranscriptionBatchStore.finishIfDone(in: container, notify: false)
        guard !RawEntryTranscriber.shared.isProcessing else { pendingIDs = []; return }
        let message = WorkflowRecovery.interruptedMessage
        let failed = RawEntryStatus.failed
        let descriptor = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.errorMessage == message })
        let ids = ((try? ModelContext(container).fetch(descriptor)) ?? [])
            .filter { $0.status == failed && $0.transcriptionAttemptID == nil }
            .map(\.id).filter { !dismissed.contains($0) }
        pendingIDs = ids
    }

    func resume(in container: ModelContainer) {
        let ids = Set(pendingIDs)
        pendingIDs = []
        guard !ids.isEmpty else { return }
        Task { await RawEntryTranscriber.shared.transcribe(ids: ids, in: container) }
    }

    func dismiss() {
        dismissed.formUnion(pendingIDs)
        pendingIDs = []
    }
}
