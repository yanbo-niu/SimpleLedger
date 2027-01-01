import Foundation
import SwiftData

/// Long press on one sentence (Beta 版 阶段 3). Before it is transcribed it can
/// be replied to, edited, ticked with others or deleted. While it is transcribed
/// and afterwards nothing (3.15): its records are corrected in the card or in the ledger.
extension ChatController {
    enum NoteAction: CaseIterable { case reply, edit, select, delete }

    /// What the input is for, besides a new sentence.
    enum Composing: Equatable {
        case reply(ChatMessage)
        /// An answer to the question that is open.
        case answer(ChatQuestion)
        case edit(ChatMessage)
    }

    func actions(for message: ChatMessage) -> [NoteAction] {
        guard message.record.canTranscribe else { return [] }
        // Nothing is ticked while a run is going, as in 「更多」.
        return isTranscribing ? [.reply, .edit, .delete] : [.reply, .edit, .select, .delete]
    }

    func start(_ action: NoteAction, on message: ChatMessage, in container: ModelContainer) {
        switch action {
        case .reply: compose(.reply(message))
        case .edit: compose(.edit(message))
        case .select: startSelecting(with: message.id)
        case .delete: askToDelete([message.id], in: container)
        }
    }

    func reply(to question: ChatQuestion) { compose(.answer(question)) }

    private func compose(_ new: Composing) {
        composing = new
        if case .edit(let message) = new { editText = message.record.originalText }
        focusRequest += 1
    }

    func stopComposing() {
        composing = nil
        editText = ""
    }

    /// The question was answered, or the sentence is gone or was transcribed.
    func checkComposing() {
        switch composing {
        case .answer(let question) where !isOpen(question): stopComposing()
        case .reply(let message) where !timeline.untranscribedIDs.contains(message.id): stopComposing()
        case .edit(let message) where !timeline.untranscribedIDs.contains(message.id): stopComposing()
        default: break
        }
    }

    // MARK: Edit

    var canSendEdit: Bool {
        guard case .edit(let message) = composing else { return false }
        return RawEntryTextEditor.canSave(editText, original: message.record.originalText)
    }

    func sendEdit(in container: ModelContainer) {
        guard canSendEdit, case .edit(let message) = composing else { return }
        let record = message.record
        do {
            try RawEntryTextEditor.save(
                editText, for: RawEntrySourceSnapshot(id: record.id, originalText: record.originalText,
                                                      createdAt: record.createdAt), in: container)
            stopComposing()
            load(in: container)
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Delete

    /// What 删除 was confirmed for: fixed when the question opens.
    struct Deletion {
        let records: [RawEntryHistoryRecord]
        let request: RawEntryDeletionRequest

        init(_ records: [RawEntryHistoryRecord]) {
            self.records = records
            request = RawEntryDeletionRequest(records: records, selectedIDs: Set(records.map(\.id)))
        }
    }

    /// 「删除 N 条」 under 选择多条.
    func askToDeleteSelected(in container: ModelContainer) {
        guard let selection, !selection.isEmpty else { return }
        askToDelete(selection, in: container)
    }

    /// One sentence or several, also those on pages that are not loaded.
    func askToDelete(_ ids: Set<UUID>, in container: ModelContainer) {
        guard !ids.isEmpty, !isConfirmingDeletion else { return }
        guard let records = try? RawEntryHistoryReader.load(in: container).filter({ ids.contains($0.id) }) else {
            errorMessage = Self.deletionFailed
            return
        }
        guard records.count == ids.count, records.allSatisfy(\.canTranscribe) else {
            errorMessage = Self.changedMessage(count: ids.count)
            return
        }
        deletion = Deletion(records)
        isConfirmingDeletion = true
    }

    /// All of them or none. Only sentences that were not transcribed and are
    /// still exactly what was confirmed; the ledger is never touched.
    func delete(_ deletion: Deletion, in container: ModelContainer) {
        isConfirmingDeletion = false
        do {
            let ids = Set(deletion.records.map(\.id))
            let now = try RawEntryHistoryReader.load(in: container).filter { ids.contains($0.id) }
            guard now.allSatisfy(\.canTranscribe), now.count == ids.count, deletion.records.allSatisfy(now.contains) else {
                throw RawEntryDeletionError.selectionChanged
            }
            guard try RawEntryBatchDeleter().delete(deletion.request, in: container) else { return }
            selection = nil
            load(in: container)
        } catch {
            let isChanged = error is RawEntryDeletionError && error as? RawEntryDeletionError != .persistenceFailed
            errorMessage = isChanged ? Self.changedMessage(count: deletion.request.count) : Self.deletionFailed
        }
    }

    private static var deletionFailed: String { String(localized: "没能删除，请再试一次。") }

    private static func changedMessage(count: Int) -> String {
        count == 1 ? String(localized: "这句话刚刚有变化，或者已经开始转录，所以没有删除。")
            : String(localized: "选中的话里有的刚刚有变化，或者已经开始转录，所以一条都没有删除。请重新选择。")
    }
}
