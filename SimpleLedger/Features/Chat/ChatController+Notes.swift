import Foundation
import SwiftData

/// Long press on one sentence: reply, edit, recall, delete (Beta 版 阶段 3).
extension ChatController {
    enum NoteAction: CaseIterable { case reply, edit, recall, delete }

    /// What the input is for, besides a new sentence.
    enum Composing: Equatable {
        case reply(ChatMessage)
        /// An answer to the question that is open.
        case answer(ChatQuestion)
        case edit(ChatMessage)
    }

    /// Why a sentence could not be recalled or edited, shown under it.
    struct NoteProblem: Equatable {
        let noteID: UUID
        let text: String
    }

    func actions(for message: ChatMessage) -> [NoteAction] {
        let record = message.record
        guard record.status != .processing else { return [.reply] }
        if record.canTranscribe { return [.reply, .edit, .delete] }
        // Results that were not agreed to are protected from deletion.
        let hasOneGroup = record.candidateGroupID != nil && !record.hasIncompleteCandidateReferences
        guard hasOneGroup else { return [.reply, .delete] }
        return record.hasValidCompletionReceipt ? [.reply, .edit, .recall, .delete] : [.reply, .edit, .recall]
    }

    func start(_ action: NoteAction, on message: ChatMessage, in container: ModelContainer) {
        noteProblem = nil
        switch action {
        case .reply: compose(.reply(message))
        case .edit: edit(message, in: container)
        case .recall: recall(message, in: container)
        case .delete: deletionRequest = message
        }
    }

    func reply(to question: ChatQuestion) { compose(.answer(question)) }

    private func compose(_ new: Composing) {
        stopFieldFix()
        composing = new
        if case .edit(let message) = new { editText = message.record.originalText }
        focusRequest += 1
    }

    func stopComposing() {
        composing = nil
        editText = ""
    }

    /// The sentence being edited, replied to or answered is gone or has changed.
    func checkComposing() {
        switch composing {
        case .answer(let question) where question.key != self.question?.key: stopComposing()
        case .reply(let message) where !timeline.noteIDs.contains(message.id),
             .edit(let message) where !timeline.noteIDs.contains(message.id): stopComposing()
        default: break
        }
    }

    // MARK: Edit

    var canSendEdit: Bool {
        guard case .edit(let message) = composing else { return false }
        return RawEntryTextEditor.canSave(editText, original: message.record.originalText)
    }

    /// A sentence with results is only taken back when the new text is sent,
    /// but one that cannot be is refused before anything is typed.
    private func edit(_ message: ChatMessage, in container: ModelContainer) {
        if !message.record.canTranscribe {
            do { try RawEntryRecall.check(message.source, in: container) } catch {
                return refuse(message, error, isEdit: true, in: container)
            }
        }
        compose(.edit(message))
    }

    func sendEdit(in container: ModelContainer) {
        guard canSendEdit, case .edit(let message) = composing else { return }
        do {
            if message.record.canTranscribe {
                try RawEntryTextEditor.save(editText, for: message.source, in: container)
            } else {
                try RawEntryRecall.recall(message.source, replacingTextWith: editText, in: container)
                expireUndo()
            }
            stopComposing()
            load(in: container)
        } catch { refuse(message, error, isEdit: !message.record.canTranscribe, in: container) }
    }

    // MARK: Recall

    private func recall(_ message: ChatMessage, in container: ModelContainer) {
        do {
            try RawEntryRecall.recall(message.source, in: container)
            expireUndo()
            load(in: container)
        } catch { refuse(message, error, isEdit: false, in: container) }
    }

    private func refuse(_ message: ChatMessage, _ error: Error, isEdit: Bool, in container: ModelContainer) {
        load(in: container)
        let reason = error.localizedDescription
        noteProblem = NoteProblem(noteID: message.id,
                                  text: isEdit ? reason + String(localized: "不能撤回，也就不能编辑。") : reason)
    }

    /// 撤销 of the last 同意 must not offer what was just taken back.
    private func expireUndo() {
        if let id = review.lastApproval?.id { review.expireUndo(id) }
    }

    // MARK: Delete

    /// Only the sentence goes. Its records stay in the ledger, and in the chat
    /// like those made with 「＋」.
    func delete(_ message: ChatMessage, in container: ModelContainer) {
        deletionRequest = nil
        let request = RawEntryDeletionRequest(records: [message.record], selectedIDs: [message.id])
        do {
            guard try RawEntryBatchDeleter().delete(request, in: container) else { return }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        keepRecords(message.postings.map(\.id), from: message.approvedAt ?? message.record.createdAt)
        load(in: container)
    }
}

extension ChatMessage {
    var source: RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: record.id, originalText: record.originalText, createdAt: record.createdAt)
    }
}
