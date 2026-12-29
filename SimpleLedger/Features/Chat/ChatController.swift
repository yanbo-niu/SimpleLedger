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

    /// Replying to or editing one sentence; `editText` is what it becomes.
    var composing: Composing?
    var editText = ""
    /// Grows by one whenever the keyboard should open for `composing`.
    var focusRequest = 0
    /// 删除 waits to be confirmed. What it is about stays while the alert closes.
    var isConfirmingDeletion = false
    var deletion: Deletion?
    /// 删掉 waits to be confirmed, for exactly this record of the results.
    var isConfirmingRemoval = false
    private(set) var removal: Removal?

    /// What was said between the notes; saved in `chat.json`.
    var talk: [ChatTalkLine] { content.lines }
    var content = ChatTalkContent()
    /// The line whose choices or buttons can still be used.
    private(set) var openLineID: UUID? { didSet { if timeline.openLineID != openLineID { timeline.openLineID = openLineID } } }
    /// What is asked now; the card comes when nothing is left to ask.
    var question: ChatQuestion? { timeline.question }
    /// Why the typed answer could not be used, and which question it was for.
    var hint: (key: ChatQuestion.Key, text: String)?
    var questionHint: String? { hint?.text }
    /// A long press can still answer these: 还不知道 was chosen before.
    var awaitedCharges: [UUID: ForeignActivityItem] = [:]
    /// The notes ticked in 选择多条; nil when it is off.
    var selection: Set<UUID>?
    /// 自己填 on a sentence that could not be transcribed.
    var fillingNote: RawEntryHistoryRecord?
    @ObservationIgnored var fillingID: UUID?
    /// The whole fare page: another account or day.
    var fareEntry: TransportFareEntry?
    var showsGuide = false
    /// 去设置 was tapped; the outer frame opens that entry and clears it.
    var opensSettings = false

    @ObservationIgnored let otherAI: OtherAITranscription
    @ObservationIgnored let transport: TransportReminder
    /// The day a tapped notification asked about; it comes before older ones.
    @ObservationIgnored var fareDay: Date?
    @ObservationIgnored private let hasKey: () -> Bool
    @ObservationIgnored private var limit = ChatTimelineReader.pageSize
    @ObservationIgnored private var transcription: Task<Void, Never>?
    @ObservationIgnored private var store: ChatTalkStore?
    @ObservationIgnored private var canSaveTalk = false
    @ObservationIgnored private var didResumeWaiting = false
    @ObservationIgnored private var editing: Editing?

    init(transcriber: RawEntryTranscriber? = nil, otherAI: OtherAITranscription? = nil, hasKey: (() -> Bool)? = nil,
         transport: TransportReminder? = nil) {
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
        self.transport = transport ?? .shared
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
        openTalk(of: container)
        do {
            var loaded = try ChatTimelineReader.load(limit: limit, talk: talk, in: container)
            forgetDeletedNotes(from: &loaded)
            review.load(sourceIDs: loaded.pendingIDs, in: container)
            loaded.openLineID = openLineID
            readCharges(in: container)
            loaded.question = nextQuestion()
            loaded.fare = nextFare(for: &loaded, in: container)
            timeline = loaded
            loadFailed = false
        } catch {
            // What is on screen stays; the page offers to read again.
            loadFailed = true
            return
        }
        backgroundRemaining = transcriber.isProcessing ? nil
            : TranscriptionBatchStore.progress(in: container).map { $0.total - $0.done }
        if review.groups.isEmpty { endFixing() }
        if let fixTarget, candidate(fixTarget) == nil { clearTarget() }
        selection?.formIntersection(timeline.untranscribedIDs)
        checkComposing()
        // Its notes were transcribed or deleted some other way.
        if let openLine, openLine.noteIDs.isDisjoint(with: timeline.untranscribedIDs) {
            openLineID = nil
            if openLine.kind == .ask { setLines(talk.filter { $0.id != openLine.id }) }
        } else if let openLine, openLine.kind == .ask, !openLine.noteIDs.isSubset(of: timeline.untranscribedIDs) {
            // 「这 N 条怎么转录？」 counts only those still there.
            let left = ChatTalkLine(id: openLine.id, kind: .ask,
                                    noteIDs: openLine.noteIDs.intersection(timeline.untranscribedIDs), date: openLine.date)
            setLines(talk.map { $0.id == left.id ? left : $0 })
        }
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
        if case .edit = composing { return sendEdit(in: container) }
        guard recorder.canSave else { return }
        if Self.isAnswer(recorder.input) {
            if receive(recorder.input, in: container) { recorder.input = "" }
            return
        }
        var quoted: ChatMessage?
        if case .reply(let message) = composing { quoted = message }
        if quoted == nil, let asked = typedQuestion, answer(asked, typed: recorder.input, in: container) { return }
        do {
            guard let id = try recorder.save(in: container) else { return }
            if let quoted {
                content.quotes[id] = ChatQuote(noteID: quoted.id, text: quoted.record.originalText)
                saveTalk()
            }
            stopComposing()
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

    func say(_ kind: ChatTalkLine.Kind, about ids: Set<UUID>, isOpen: Bool = false) {
        let line = ChatTalkLine(kind: kind, noteIDs: ids)
        if isOpen { openLineID = line.id }
        setLines(talk + [line])
        showEnd()
    }

    /// 「转录 N 条」: asks first, nothing is sent or copied yet.
    /// With 选择多条 on, only what is ticked.
    func askHowToTranscribe() {
        let ids = (selection ?? timeline.untranscribedIDs).intersection(timeline.untranscribedIDs)
        guard !isTranscribing, !isAsking, !ids.isEmpty else { return }
        selection = nil
        say(.ask, about: ids, isOpen: true)
    }

    /// 选择多条 takes the place of an open 「怎么转录？」.
    func closeAsk() {
        guard let id = openLineID, isAsking else { return }
        openLineID = nil
        setLines(talk.filter { $0.id != id })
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
        guard !didResumeWaiting else { return }
        didResumeWaiting = true
        guard openLineID == nil, !isTranscribing, !timeline.untranscribedIDs.isEmpty, otherAI.waiting.isWaiting() else { return }
        if let line = talk.last(where: \.asksForAnswer), !line.noteIDs.isDisjoint(with: timeline.untranscribedIDs) {
            openLineID = line.id
            return
        }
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

    // MARK: Questions

    /// The question on screen stays until it is answered, also when results
    /// of other notes arrive. Nothing is asked while a record is corrected.
    private func nextQuestion() -> ChatQuestion? {
        guard !isFixing else { return nil }
        let left = ChatQuestions.all(for: review, unspecified: content.unspecified)
        // What a foreign payment really cost is asked once nothing waits for 同意.
        let next = left.first { $0.key == question?.key } ?? left.first
            ?? (review.groups.isEmpty ? content.charges.first.flatMap { chargeQuestion($0) } : nil)
        if next?.key != question?.key, hint?.key == question?.key { hint = nil }
        return next
    }

    /// A bare amount or the name of a choice. False: it is an ordinary note.
    private func answer(_ question: ChatQuestion, typed text: String, in container: ModelContainer) -> Bool {
        switch ChatQuestions.read(text, for: question) {
        case .newNote:
            // Written as a reply to the question, it is never a new sentence.
            guard case .answer = composing else { return false }
            hint = (question.key, String(localized: "没看懂这个回答，请点上面的选项，或者写选项的名字。"))
            showEnd()
        case .unclear:
            hint = (question.key, String(localized: "没看懂这个金额，请只写大于 0 的数字，最多两位小数。"))
            showEnd()
        case .option(let option) where [.remove, .edit, .otherDate, .fillIn].contains(option.answer):
            // These open something first; typing their name does not count.
            guard case .answer = composing else { return false }
            hint = (question.key, String(localized: "请点上面的「\(option.title)」。"))
            showEnd()
        case .option(let option):
            choose(option, for: question, in: container)
            // 没坐车 is only saved a moment later.
            if !isOpen(question) || option.answer == .noRide { recorder.input = "" }
        case .amount(let cents) where question.key.topic == .fare:
            saveFare(cents, for: question, typed: text, in: container)
        case .amount(let cents) where question.key.topic == .charge:
            saveCharge(cents, for: question, typed: text, in: container)
        case .amount(let cents):
            guard let id = question.key.candidateID, let currency = question.amountCurrency,
                  let group = review.group(for: question.key.sourceID) else { return false }
            review.fillAmount(Money.formatted(cents, currency: currency), candidateID: id, in: group, container: container)
            if review.errorMessage == nil { recorder.input = "" }
            finish(question, reply: text.trimmingCharacters(in: .whitespacesAndNewlines), in: container)
        }
        return true
    }

    func choose(_ option: ChatQuestion.Option, for question: ChatQuestion, in container: ModelContainer) {
        switch question.key.topic {
        case .fare: return chooseFare(option, for: question, in: container)
        case .charge: return chooseCharge(option, for: question, in: container)
        default: break
        }
        guard question.key == self.question?.key, let group = review.group(for: question.key.sourceID) else { return }
        guard let id = question.key.candidateID else {
            if option.answer == .edit {
                edit(nil, in: group, for: question)
            } else {
                review.acknowledgeGroup(group, in: container)
                finish(question, reply: option.title, in: container)
            }
            return
        }
        func change(_ edit: (inout CandidateEditDraft) -> Void) {
            review.change(candidateID: id, in: group, container: container) {
                $0.settledDoubts = question.settles
                edit(&$0)
            }
        }
        switch option.answer {
        case .account(let account):
            review.chooseAccount(account, candidateID: id, in: group, container: container, settling: question.settles)
        case .unspecified:
            review.chooseAccount(nil, candidateID: id, in: group, container: container, settling: question.settles)
            if review.errorMessage == nil { leaveUnspecified([id]) }
        case .expense: change { $0.setNature(isIncome: false) }
        case .income: change { $0.setNature(isIncome: true) }
        case .currency(let code):
            let groups = (try? AccountStore.groups(in: container)) ?? []
            change { $0.changeCurrency(code, groups: groups) }
        case .category(let category): change { $0.category = category }
        case .date(let date): change { $0.date = LedgerTransaction.transactionCalendar.startOfDay(for: date) }
        case .fine: change { _ in }
        case .remove: review.remove(candidateID: id, in: group, container: container)
        case .edit: return edit(id, in: group, for: question)
        case .otherDate, .noRide, .fillIn, .notYet: return
        }
        finish(question, reply: option.title, in: container)
    }

    /// Keeps the question and its answer, then goes on to the next one. A
    /// refused answer keeps nothing: the alert says why.
    private func finish(_ question: ChatQuestion, reply: String, in container: ModelContainer) {
        if review.errorMessage == nil {
            let notes: Set<UUID> = [question.key.sourceID]
            setLines(talk + [ChatTalkLine(kind: .question(question.text, detail: question.detail), noteIDs: notes),
                             ChatTalkLine(kind: .reply(reply), noteIDs: notes)])
        }
        load(in: container)
        showEnd()
    }

    // MARK: The editor

    private struct Editing {
        let sourceID: UUID
        let revision: Int
        /// nil: a record is being added.
        let candidateID: UUID?
        let known: Set<UUID>
        let question: ChatQuestion?
    }

    /// Without a record: the first one that needs something.
    private func edit(_ candidateID: UUID?, in group: PendingReviewGroup, for question: ChatQuestion? = nil) {
        if let candidateID { review.edit(candidateID: candidateID, in: group) } else { review.editFirst(in: group) }
        editing = Editing(sourceID: group.sourceID, revision: group.snapshot.revision,
                          candidateID: review.editingSession?.draft.id, known: Set(group.snapshot.candidates.map(\.id)),
                          question: question)
    }

    func add(to group: PendingReviewGroup) {
        review.add(to: group)
        editing = Editing(sourceID: group.sourceID, revision: group.snapshot.revision, candidateID: nil,
                          known: Set(group.snapshot.candidates.map(\.id)), question: nil)
    }

    /// What was saved in the editor answers the question, and an account left
    /// open there was left open on purpose.
    func editorClosed(in container: ModelContainer) {
        let before = editing
        editing = nil
        load(in: container)
        guard let before, let group = review.group(for: before.sourceID),
              group.snapshot.revision != before.revision else { return }
        let candidates = group.snapshot.candidates
        leaveUnspecified(candidates.filter {
            ($0.id == before.candidateID || !before.known.contains($0.id)) && $0.movements.isEmpty
        }.map(\.id))
        guard let question = before.question else { return load(in: container) }
        let isRemoved = before.candidateID.map { id in !candidates.contains { $0.id == id } } ?? false
        finish(question, reply: isRemoved ? String(localized: "删掉这一笔") : String(localized: "自己改好了"), in: container)
    }

    // MARK: Keeping the talk

    /// The file is read once; it lies beside the database.
    private func openTalk(of container: ModelContainer) {
        guard !canSaveTalk else { return }
        let store = store ?? ChatTalkStore(url: container.configurations.first { !$0.isStoredInMemoryOnly }
            .map { ChatTalkStore.url(beside: $0.url) })
        self.store = store
        guard var saved = store.load() else { return }
        canSaveTalk = true
        // Anything said while it could not be read comes after it.
        saved.lines += content.lines
        saved.unspecified.formUnion(content.unspecified)
        saved.quotes.merge(content.quotes) { _, new in new }
        content = saved
    }

    func setLines(_ lines: [ChatTalkLine]) {
        content.lines = lines
        timeline.talk = lines
        saveTalk()
    }

    private func leaveUnspecified(_ ids: [UUID]) {
        guard !Set(ids).isSubset(of: content.unspecified) else { return }
        content.unspecified.formUnion(ids)
        saveTalk()
    }

    func saveTalk() {
        guard canSaveTalk else { return }
        var saved = content
        // An open 「怎么转录？」 is only a panel until something is chosen.
        saved.lines.removeAll { $0.kind == .ask && $0.id == openLineID }
        store?.save(saved)
    }

    /// Lines about notes the user has deleted go with them.
    private func forgetDeletedNotes(from loaded: inout ChatTimeline) {
        let left = talk.filter { $0.noteIDs.isEmpty || !$0.noteIDs.isDisjoint(with: loaded.noteIDs) }
        // A sentence that is gone is not kept in the replies to it either.
        let quotes = content.quotes.filter { loaded.noteIDs.contains($0.key) }.mapValues { quote in
            loaded.noteIDs.contains(quote.noteID) ? quote : ChatQuote(noteID: quote.noteID, text: nil)
        }
        guard left.count < talk.count || quotes != content.quotes else { return }
        content.lines = left
        content.quotes = quotes
        loaded.talk = left
        saveTalk()
    }

    /// The sentence a reply is about.
    func quote(for id: UUID) -> ChatQuote? { content.quotes[id] }

    /// A record made with 「＋」.
    func recorded(_ id: UUID, in container: ModelContainer) {
        setLines(talk + [ChatTalkLine(kind: .recorded([id]), noteIDs: [])])
        load(in: container)
        askCharges(of: timeline.recorded[id].map { [$0] } ?? [], in: container)
        showEnd()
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
        let posted = Set(groups.map(\.sourceID))
        askCharges(of: timeline.messages.filter { posted.contains($0.id) }.flatMap(\.postings), in: container)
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

    /// 改好了: something may have to be asked again.
    func finishFixing(in container: ModelContainer) {
        endFixing()
        load(in: container)
    }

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
            edit(candidate.id, in: group)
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
        stopComposing()
        fixField = fixField == field ? nil : field
        fixText = ""
    }

    func stopFieldFix() {
        fixField = nil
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
        if account == nil, review.errorMessage == nil { leaveUnspecified([target.candidateID]) }
        finishChange(in: container)
    }

    func choose(category: TransactionCategory, in container: ModelContainer) {
        change(in: container) { $0.category = category }
    }

    func choose(date: Date, in container: ModelContainer) {
        change(in: container) { $0.date = LedgerTransaction.transactionCalendar.startOfDay(for: date) }
    }

    /// The record 删掉 was tapped for, and the question it was a choice of.
    struct Removal {
        let target: FixTarget
        var question: ChatQuestion?
        var option: ChatQuestion.Option?
    }

    /// From 「改哪里？」.
    func askToRemoveRecord() {
        guard let fixTarget else { return }
        removal = Removal(target: fixTarget)
        isConfirmingRemoval = true
    }

    /// From a question about the record.
    func askToRemove(_ option: ChatQuestion.Option, for question: ChatQuestion) {
        guard let id = question.key.candidateID else { return }
        removal = Removal(target: FixTarget(sourceID: question.key.sourceID, candidateID: id), question: question, option: option)
        isConfirmingRemoval = true
    }

    /// Does nothing when that record is no longer the one on screen.
    func remove(_ removal: Removal, in container: ModelContainer) {
        isConfirmingRemoval = false
        if let question = removal.question, let option = removal.option {
            choose(option, for: question, in: container)
        } else if fixTarget == removal.target {
            removeRecord(in: container)
        }
    }

    private func removeRecord(in container: ModelContainer) {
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
