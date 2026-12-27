import Foundation
import Observation
import SwiftData

/// State and actions of the chat page. Reading goes through
/// `ChatTimelineReader`; every write goes through the recorder, the
/// transcriber or `PendingReviewController`, as in 经典版.
@MainActor
@Observable
final class ChatController {
    /// The record being corrected in the card.
    struct FixTarget: Equatable {
        let sourceID: UUID
        let candidateID: UUID
    }
    enum FixField: CaseIterable { case amount, category, account, date, description }

    private(set) var timeline = ChatTimeline() { didSet { sections = timeline.sections() } }
    private(set) var sections = ChatTimeline().sections()
    private(set) var loadFailed = false
    /// A run the system continues for an earlier process: how many are left.
    private(set) var backgroundRemaining: Int?
    let review = PendingReviewController()
    let recorder = RawEntryRecorder()
    let transcriber: RawEntryTranscriber
    var errorMessage: String?
    var notice: String?

    /// 不同意 was tapped: the card asks which record is wrong.
    private(set) var isFixing = false
    private(set) var fixTarget: FixTarget?
    private(set) var fixField: FixField?
    /// Typed in the bottom input for 金额 or 内容.
    var fixText = ""
    /// Grows by one whenever the chat should show its end.
    private(set) var scrollRequest = 0

    @ObservationIgnored private var limit = ChatTimelineReader.pageSize
    @ObservationIgnored private var transcription: Task<Void, Never>?

    init(transcriber: RawEntryTranscriber? = nil) {
        #if DEBUG
        self.transcriber = transcriber ?? Stage22UITestSupport.makeTranscriber()
            ?? DemoRecordingSupport.makeTranscriber() ?? .shared
        #else
        self.transcriber = transcriber ?? .shared
        #endif
    }

    // MARK: Reading

    /// Settles a run that ended while the app was closed, then reads.
    func recoverAndLoad(in container: ModelContainer) async {
        await RawEntryTranscriber.refreshLiveBackgroundTokens()
        do {
            _ = try RawEntryTranscriber.recoverInterrupted(in: container)
            TranscriptionBatchStore.finishIfDone(in: container, notify: false)
            load(in: container)
        } catch { loadFailed = true }
    }

    func load(in container: ModelContainer) {
        do {
            timeline = try ChatTimelineReader.load(limit: limit, in: container)
            loadFailed = false
        } catch {
            // What is on screen stays; the page offers to read again.
            loadFailed = true
            return
        }
        backgroundRemaining = transcriber.isProcessing ? nil
            : TranscriptionBatchStore.progress(in: container).map { $0.total - $0.done }
        review.load(sourceIDs: timeline.pendingIDs, in: container)
        if review.groups.isEmpty { endFixing() }
        if let fixTarget, candidate(fixTarget) == nil { clearTarget() }
    }

    func loadOlder(in container: ModelContainer) {
        guard timeline.hasOlder else { return }
        do {
            try ChatTimelineReader.addOlder(to: &timeline, in: container)
            limit = max(limit, timeline.messages.count)
        } catch { loadFailed = true }
    }

    /// The next read starts from the newest page again.
    func forgetOlder() { limit = ChatTimelineReader.pageSize }

    func showEnd() { scrollRequest += 1 }

    // MARK: Sending and transcribing

    var remaining: Int? {
        transcriber.isProcessing ? max(1, transcriber.totalCount - transcriber.completedCount) : backgroundRemaining
    }
    var isTranscribing: Bool { remaining != nil }

    /// Saves the sentence only; nothing is sent to an AI.
    func send(in container: ModelContainer) {
        guard recorder.canSave else { return }
        do {
            guard try recorder.save(in: container) != nil else { return }
            // The chat goes to its end; older pages are read again on the way up.
            limit = ChatTimelineReader.pageSize
            load(in: container)
            showEnd()
        } catch { errorMessage = error.localizedDescription }
    }

    func transcribe(in container: ModelContainer) {
        let ids = timeline.untranscribedIDs
        guard !isTranscribing, !ids.isEmpty else { return }
        transcription = Task {
            await transcriber.transcribe(ids: ids, in: container)
            transcription = nil
            load(in: container)
            showEnd()
        }
        showEnd()
    }

    func stopTranscribing() {
        transcriber.cancel()
        transcription?.cancel()
    }

    // MARK: The card

    var candidateCount: Int { review.groups.reduce(0) { $0 + $1.candidateCount } }
    /// Originals 同意 posts now. One with something missing stays on the card;
    /// one without any record has its own button (无需入账).
    var agreeable: [PendingReviewGroup] { review.groups.filter { $0.isApprovable && $0.candidateCount > 0 } }

    func agree(in container: ModelContainer) {
        let groups = agreeable
        guard !groups.isEmpty, !isTranscribing else { return }
        endFixing()
        review.confirm(groups, in: container)
        // Each reason is written next to its records instead.
        review.resultMessage = nil
        load(in: container)
        showEnd()
    }

    func undo(in container: ModelContainer) {
        review.undoLastApproval(in: container)
        load(in: container)
        showEnd()
    }

    func closeWithoutPosting(_ group: PendingReviewGroup, in container: ModelContainer) {
        guard group.candidateCount == 0 else { return }
        review.confirm(group, in: container)
        load(in: container)
    }

    func acknowledge(_ group: PendingReviewGroup, in container: ModelContainer) {
        review.acknowledgeGroup(group, in: container)
        load(in: container)
    }

    // MARK: Correcting one record

    func disagree() { isFixing = true }

    func endFixing() {
        isFixing = false
        clearTarget()
    }

    private func clearTarget() {
        fixTarget = nil
        fixField = nil
        fixText = ""
    }

    func candidate(_ target: FixTarget) -> ParsedTransactionCandidate? {
        review.group(for: target.sourceID)?.snapshot.candidates.first { $0.id == target.candidateID }
    }

    /// An ordinary expense or income is corrected in the card; anything with
    /// its own account changes, or with something missing, opens the editor.
    func pick(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) {
        let target = FixTarget(sourceID: group.sourceID, candidateID: candidate.id)
        guard isFixing, Self.isSimple(candidate), (group.issues[candidate.id] ?? []).isEmpty else {
            clearTarget()
            review.edit(candidate, in: group)
            return
        }
        let closes = fixTarget == target
        clearTarget()
        if !closes { fixTarget = target }
    }

    static func isSimple(_ candidate: ParsedTransactionCandidate) -> Bool {
        (candidate.type == .personalExpense || candidate.type == .personalIncome)
            && candidate.currency != nil && candidate.paymentMethod != .rmb
            && !candidate.hasCrossCurrencyMovement && !CandidatePresentation.movementsDiffer(candidate)
    }

    func choose(_ field: FixField) {
        fixField = fixField == field ? nil : field
        fixText = ""
    }

    /// 金额 and 内容 are typed in the bottom input.
    var isTypingFix: Bool { fixField == .amount || fixField == .description }

    var canSendFix: Bool { !fixText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func sendFix(in container: ModelContainer) {
        guard canSendFix, let target = fixTarget, let group = review.group(for: target.sourceID) else { return }
        let text = fixText.trimmingCharacters(in: .whitespacesAndNewlines)
        if fixField == .amount {
            review.fillAmount(text, candidateID: target.candidateID, in: group, container: container)
        } else {
            review.change(candidateID: target.candidateID, in: group, container: container) { $0.description = text }
        }
        finishChange(in: container)
    }

    func choose(account: UUID?, in container: ModelContainer) {
        guard let target = fixTarget, let group = review.group(for: target.sourceID) else { return }
        review.chooseAccount(account, candidateID: target.candidateID, in: group, container: container)
        finishChange(in: container)
    }

    func choose(category: TransactionCategory, in container: ModelContainer) {
        change(in: container) { $0.category = category }
    }

    func choose(date: Date, in container: ModelContainer) {
        change(in: container) { $0.date = LedgerTransaction.transactionCalendar.startOfDay(for: date) }
    }

    func removeRecord(in container: ModelContainer) {
        guard let target = fixTarget, let group = review.group(for: target.sourceID) else { return }
        review.remove(candidateID: target.candidateID, in: group, container: container)
        finishChange(in: container)
    }

    private func change(in container: ModelContainer, _ edit: (inout CandidateEditDraft) -> Void) {
        guard let target = fixTarget, let group = review.group(for: target.sourceID) else { return }
        review.change(candidateID: target.candidateID, in: group, container: container, edit)
        finishChange(in: container)
    }

    /// A refused change keeps what was typed and the open choice.
    private func finishChange(in container: ModelContainer) {
        if review.errorMessage == nil {
            fixField = nil
            fixText = ""
        }
        load(in: container)
    }
}
