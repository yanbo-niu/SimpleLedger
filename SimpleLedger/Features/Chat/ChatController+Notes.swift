import Foundation
import SwiftData

/// Long press on one sentence (Beta 版 阶段 3). Before it is transcribed it can
/// be replied to, edited or taken back; afterwards only replied to: its records
/// are corrected in the card or in the ledger.
extension ChatController {
    enum NoteAction: CaseIterable { case reply, edit, recall }

    /// What the input is for, besides a new sentence.
    enum Composing: Equatable {
        case reply(ChatMessage)
        /// An answer to the question that is open.
        case answer(ChatQuestion)
        case edit(ChatMessage)
    }

    func actions(for message: ChatMessage) -> [NoteAction] {
        message.record.canTranscribe ? [.reply, .edit, .recall] : [.reply]
    }

    func start(_ action: NoteAction, on message: ChatMessage) {
        switch action {
        case .reply: compose(.reply(message))
        case .edit: compose(.edit(message))
        case .recall: recallRequest = message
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

    /// The question was answered, or the sentence is gone or was transcribed.
    func checkComposing() {
        switch composing {
        case .answer(let question) where question.key != self.question?.key: stopComposing()
        case .reply(let message) where !timeline.noteIDs.contains(message.id): stopComposing()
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

    // MARK: Recall

    /// Takes a sentence that was not transcribed out of the chat.
    func recall(_ message: ChatMessage, in container: ModelContainer) {
        recallRequest = nil
        guard message.record.canTranscribe else { return }
        let request = RawEntryDeletionRequest(records: [message.record], selectedIDs: [message.id])
        do {
            guard try RawEntryBatchDeleter().delete(request, in: container) else { return }
            load(in: container)
        } catch {
            // Its state changed after the menu was opened.
            errorMessage = error as? RawEntryDeletionError == .persistenceFailed
                ? String(localized: "没能撤回，请再试一次。")
                : String(localized: "这句话正在转录或已经转录，不能撤回。")
        }
    }
}
