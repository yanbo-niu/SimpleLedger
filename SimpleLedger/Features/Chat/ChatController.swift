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

    /// What was said about transcribing since the app was opened.
    private(set) var talk: [ChatTalkLine] = [] { didSet { timeline.talk = talk } }
    /// The line whose choices or buttons can still be used.
    private(set) var openLineID: UUID?
    /// 去设置 was tapped; the outer frame opens that entry and clears it.
    var opensSettings = false

    @ObservationIgnored let otherAI: OtherAITranscription
    @ObservationIgnored private let hasKey: () -> Bool
    @ObservationIgnored private var limit = ChatTimelineReader.pageSize
    @ObservationIgnored private var transcription: Task<Void, Never>?

    init(transcriber: RawEntryTranscriber? = nil, otherAI: OtherAITranscription? = nil, hasKey: (() -> Bool)? = nil) {
        #if DEBUG
        let stand = transcriber ?? Stage22UITestSupport.makeTranscriber() ?? DemoRecordingSupport.makeTranscriber()
        self.transcriber = stand ?? .shared
        // A stand-in answers without a key.
        self.hasKey = hasKey ?? (stand == nil ? Self.savedKeyExists : { !StageChatTestSupport.hasNoKey })
        #else
        self.transcriber = transcriber ?? .shared
        self.hasKey = hasKey ?? Self.savedKeyExists
        #endif
        self.otherAI = otherAI ?? .shared
    }

    /// An unreadable keychain counts as "yes": the run then says what is wrong.
    private static func savedKeyExists() -> Bool {
        (try? AIProvider.saved(in: .standard).keyStore().containsKey()) ?? true
    }

    // MARK: Reading

    /// Settles a run that ended while the app was closed, then reads.
    func recoverAndLoad(in container: ModelContainer) async {
        await RawEntryTranscriber.refreshLiveBackgroundTokens()
        do {
            _ = try RawEntryTranscriber.recoverInterrupted(in: container)
            TranscriptionBatchStore.finishIfDone(in: container, notify: false)
            load(in: container)
            resumeWaiting()
        } catch { loadFailed = true }
    }

    func load(in container: ModelContainer) {
        do {
            var loaded = try ChatTimelineReader.load(limit: limit, in: container)
            loaded.talk = talk
            timeline = loaded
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
        // Its notes were transcribed or deleted some other way.
        if let openLine, openLine.noteIDs.isDisjoint(with: timeline.untranscribedIDs) { openLineID = nil }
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

    /// Saves the sentence only; nothing is sent to an AI. An answer of an
    /// outside AI pasted here is read as its results instead.
    func send(in container: ModelContainer) {
        guard recorder.canSave else { return }
        if Self.isAnswer(recorder.input) {
            if receive(recorder.input, in: container) { recorder.input = "" }
            return
        }
        do {
            guard try recorder.save(in: container) != nil else { return }
            // The chat goes to its end; older pages are read again on the way up.
            limit = ChatTimelineReader.pageSize
            load(in: container)
            showEnd()
        } catch { errorMessage = error.localizedDescription }
    }

    private func transcribe(_ ids: Set<UUID>, in container: ModelContainer) {
        transcription = Task {
            await transcriber.transcribe(ids: ids, in: container)
            transcription = nil
            load(in: container)
            showEnd()
        }
    }

    func stopTranscribing() {
        transcriber.cancel()
        transcription?.cancel()
    }

    // MARK: How to transcribe

    private var openLine: ChatTalkLine? { talk.last { $0.id == openLineID } }
    /// 「怎么转录？」 waits for a choice.
    var isAsking: Bool { openLine?.kind == .ask }
    /// The prompt was copied and the answer has not come back yet.
    var isWaitingForAnswer: Bool { openLine.map { $0.kind != .ask && $0.kind != .noKey } ?? false }

    private func say(_ kind: ChatTalkLine.Kind, about ids: Set<UUID>, isOpen: Bool = false) {
        let line = ChatTalkLine(kind: kind, noteIDs: ids)
        talk.append(line)
        if isOpen { openLineID = line.id }
        showEnd()
    }

    /// 「转录 N 条」: asks first, nothing is sent or copied yet.
    func askHowToTranscribe() {
        let ids = timeline.untranscribedIDs
        guard !isTranscribing, !isAsking, !ids.isEmpty else { return }
        say(.ask, about: ids, isOpen: true)
    }

    func choose(_ way: ChatTalkLine.Way, for line: ChatTalkLine, in container: ModelContainer) {
        guard line.id == openLineID, !isTranscribing else { return }
        load(in: container)
        let ids = line.noteIDs.intersection(timeline.untranscribedIDs)
        openLineID = nil
        guard !ids.isEmpty else { return }
        say(.chosen(way), about: ids)
        switch way {
        case .api:
            if hasKey() { transcribe(ids, in: container) } else { say(.noKey, about: ids, isOpen: true) }
        case .otherAI:
            if copyPrompt(for: ids, in: container) { say(.copied, about: ids, isOpen: true) }
        case .later:
            break
        }
    }

    func copyAgain(for line: ChatTalkLine, in container: ModelContainer) {
        load(in: container)
        let ids = line.noteIDs.intersection(timeline.untranscribedIDs)
        guard line.id == openLineID, !ids.isEmpty, copyPrompt(for: ids, in: container) else { return }
        notice = String(localized: "已复制提示词")
    }

    private func copyPrompt(for ids: Set<UUID>, in container: ModelContainer) -> Bool {
        let isCopied = otherAI.copyPrompt(noteIDs: ids, in: container)
        if !isCopied { errorMessage = String(localized: "没能复制提示词，请再试一次。") }
        return isCopied
    }

    /// The app was closed while the user was in the other AI: the buttons are
    /// needed again. Uses the 30 minutes 经典版 waits; the clipboard is not read.
    private func resumeWaiting() {
        guard talk.isEmpty, !isTranscribing, !timeline.untranscribedIDs.isEmpty, otherAI.waiting.isWaiting() else { return }
        say(.copied, about: timeline.untranscribedIDs, isOpen: true)
    }

    static func isAnswer(_ text: String) -> Bool {
        text.contains(OtherAIPrompt.marker) || OtherAICSVReader.read(text) != nil
    }

    /// Reads an outside AI's answer into the card. False when it could not be saved.
    @discardableResult
    func receive(_ text: String, in container: ModelContainer) -> Bool {
        let asked = openLine?.noteIDs ?? timeline.untranscribedIDs
        let outcome: OtherAIImport.Outcome
        do {
            outcome = try OtherAIImport.run(text, in: container)
        } catch {
            errorMessage = String(localized: "没能保存，没有加入任何记录，请再试一次。")
            return false
        }
        switch outcome {
        case .invalid:
            if text.contains(OtherAIPrompt.marker) {
                say(.stillPrompt, about: asked, isOpen: true)
            } else {
                let start = Self.start(of: text)
                if !start.isEmpty { say(.pasted(start), about: asked) }
                say(.unreadable, about: asked, isOpen: true)
            }
        case let .done(result):
            let before = Set(timeline.pendingIDs)
            limit = ChatTimelineReader.pageSize
            load(in: container)
            openLineID = nil
            say(.answer, about: Set(timeline.pendingIDs).subtracting(before))
            let details = Self.problemDetails(result)
            if details.isEmpty {
                otherAI.waiting.end()
            } else {
                let title = result.addedRows == 0 ? String(localized: "没有加入任何记录") : String(localized: "有几行没能加入")
                let left = asked.intersection(timeline.untranscribedIDs)
                say(.problems(title: title, details: details), about: left, isOpen: !left.isEmpty)
            }
        }
        return true
    }

    private static func start(of text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 24 ? line.prefix(24) + "…" : line
    }

    private static func problemDetails(_ result: OtherAIImport.Result) -> [String] {
        var details = OtherAITranscription.problemLines(result)
        if result.skippedRows > 0 {
            details.append(String(localized: "\(result.skippedRows) 笔跳过（原文已处理或找不到）"))
        }
        if result.editedNotes > 0 {
            details.append(String(localized: "改过的原文还没转录，点「再复制一次」拿新的提示词。"))
        }
        if result.problems.contains(where: { $0.reason != .noteEdited }) {
            details.append(String(localized: "没加入的原文还没转录，可以重新转录，或请 AI 改好再粘贴。"))
        }
        return details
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
