import Foundation
import SwiftData

/// Beta 版 阶段 4: two questions that are not about results waiting for 同意:
/// a day's transport fare, and what a foreign payment really cost.
extension ChatController {
    /// The question a bare number or the name of a choice answers. The fare
    /// only while it is the last thing said; later on it takes a reply.
    var typedQuestion: ChatQuestion? {
        if case .answer(let question) = composing { return question }
        return question ?? (isFareLast ? timeline.fare : nil)
    }

    private var isFareLast: Bool {
        guard let fare = timeline.fare, case .question(let last) = sections.last?.items.last else { return false }
        return last.key == fare.key
    }

    /// Whether an answer to it is still of use.
    func isOpen(_ question: ChatQuestion) -> Bool {
        question.key == self.question?.key || question.key == timeline.fare?.key
            || (question.key.topic == .charge && awaitedCharges[question.key.sourceID] != nil)
    }

    /// The question and its answer stay in the chat, then the next one comes.
    private func keep(_ question: ChatQuestion, reply: String, then more: [ChatTalkLine.Kind] = [],
                      in container: ModelContainer) {
        let kinds = [.question(question.text, detail: nil), .reply(reply)] + more
        if hint?.key == question.key { hint = nil }
        let lines = kinds.map { ChatTalkLine(kind: $0, noteIDs: []) }
        reveals.keepQuiet(lines[0].id.uuidString)
        setLines(talk + lines)
        stopComposing()
        load(in: container)
        showEnd()
    }

    // MARK: Transport fare

    /// The oldest day without a fare. It is asked where it was first asked
    /// that day; nothing new is asked while something else waits for an answer.
    func nextFare(for loaded: inout ChatTimeline, in container: ModelContainer) -> ChatQuestion? {
        let old = talk.filter(\.isFare)
        // Unreadable records: ask nothing.
        guard let day = missingFareDays(in: container)?.asked(first: fareDay) else {
            if !old.isEmpty { replaceFareLines(with: nil, in: &loaded) }
            return nil
        }
        let key = TransportFareDays.key(day)
        let isPlaced = old.count == 1 && old[0].kind == .fare(key) && LedgerClock.day(of: old[0].date) == LedgerClock.today
        if !isPlaced {
            let isQuiet = loaded.question == nil && openLineID == nil && !isTranscribing && composing == nil
            guard isQuiet || day == fareDay else { return nil }
            replaceFareLines(with: ChatTalkLine(kind: .fare(key), noteIDs: []), in: &loaded)
        }
        return fareQuestion(day, in: container)
    }

    private func replaceFareLines(with line: ChatTalkLine?, in loaded: inout ChatTimeline) {
        content.lines = talk.filter { !$0.isFare } + (line.map { [$0] } ?? [])
        loaded.talk = content.lines
        saveTalk()
    }

    private func missingFareDays(in container: ModelContainer) -> [Date]? {
        guard transport.state.isEnabled else { return [] }
        let oldest = TransportFareDays.offset(-TransportFareDays.lookBackDays, from: LedgerClock.today)
        guard let recorded = try? TransportFareDays.recorded(from: oldest, in: container) else { return nil }
        return TransportFareDays.missing(transport.state, recorded: recorded, now: LedgerClock.now)
    }

    private func fareQuestion(_ day: Date, in container: ModelContainer) -> ChatQuestion {
        let key = TransportFareDays.key(day)
        let noRide = ChatQuestion.Option(answer: .noRide, title: String(localized: "没坐车"))
        let fillIn = ChatQuestion.Option(answer: .fillIn, title: String(localized: "自己填"))
        var question = ChatQuestion(key: .init(sourceID: Self.fareID, candidateID: nil, topic: .fare, detail: key),
                                    text: String(localized: "\(AppDateFormat.string(day, "M月d日"))的交通费花了多少？"),
                                    options: [noRide])
        do {
            question.amountCurrency = try TransportFareAccount.resolve(transport.state.accountID, in: container).line.currency
            // It was refused once, e.g. for too little money on the card.
            if hint?.key == question.key { question.options.append(fillIn) }
        } catch {
            question.detail = error.localizedDescription
            question.options = [fillIn, noRide]
        }
        return question
    }

    private static let fareID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    func chooseFare(_ option: ChatQuestion.Option, for question: ChatQuestion, in container: ModelContainer) {
        guard isOpen(question), let day = question.key.detail.flatMap(TransportFareDays.day) else { return }
        switch option.answer {
        case .fillIn: fareEntry = TransportFareEntry(day: day, typed: "")
        case .noRide:
            Task {
                await transport.skip(day, in: container)
                fareDay = nil
                keep(question, reply: option.title, in: container)
            }
        default: break
        }
    }

    func saveFare(_ cents: Int64, for question: ChatQuestion, typed: String, in container: ModelContainer) {
        guard isOpen(question), let currency = question.amountCurrency,
              let day = question.key.detail.flatMap(TransportFareDays.day) else { return }
        let id = UUID()
        do {
            try TransportFareSaver.save(id: id, day: day, text: Money.formatted(cents, currency: currency),
                                        accountID: transport.state.accountID, in: container)
        } catch {
            // What was typed stays in the input.
            hint = (question.key, error.localizedDescription)
            load(in: container)
            showEnd()
            return
        }
        recorder.input = ""
        fareSaved(TransportFareEntry(day: day, typed: ""), savedDay: day, in: container)
        keep(question, reply: typed.trimmingCharacters(in: .whitespacesAndNewlines), then: [.recorded([id])], in: container)
    }

    private func fareSaved(_ entry: TransportFareEntry, savedDay: Date, in container: ModelContainer) {
        fareDay = nil
        transport.entrySaved(entry, savedDay: savedDay)
        Task { await transport.refresh(in: container) }
    }

    /// The whole page saved a fare, perhaps on another day.
    func fareRecorded(_ id: UUID, in container: ModelContainer) {
        fareDay = nil
        hint = nil
        recorded(id, in: container)
    }

    /// A tapped notification: its day is asked in the chat. What could not be
    /// saved before, or a day that is settled or too old, opens the page.
    func openFare(_ entry: TransportFareEntry, in container: ModelContainer) {
        let isMissing = missingFareDays(in: container)?.contains(entry.day) ?? false
        let isAccountReady = (try? TransportFareAccount.resolve(transport.state.accountID, in: container)) != nil
        guard isMissing, isAccountReady, entry.typed.isEmpty else {
            fareEntry = entry
            return
        }
        fareDay = entry.day
        load(in: container)
        showEnd()
    }

    // MARK: Actual charge

    /// Which charges are still open; read only while there is one to ask.
    func readCharges(in container: ModelContainer) {
        let ids = Set(content.charges).union(talk.compactMap { if case .charge(let id, _) = $0.kind { id } else { nil } })
        guard !ids.isEmpty else { return awaitedCharges = [:] }
        // Unreadable now: nothing is forgotten.
        guard let items = try? ForeignActivityReader.load(in: container) else { return awaitedCharges = [:] }
        awaitedCharges = Dictionary(items.filter { ids.contains($0.id) && $0.isAwaiting && $0.kind == .cardSpend }
            .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let left = content.charges.filter { awaitedCharges[$0] != nil }
        guard left != content.charges else { return }
        content.charges = left
        saveTalk()
    }

    /// Right after 同意 or 「＋」; older records in 待补充 are not brought up.
    func askCharges(of postings: [ChatPosting], in container: ModelContainer) {
        let ids = postings.filter(\.isAwaitingCharge).map(\.id).filter { !content.charges.contains($0) }
        guard !ids.isEmpty else { return }
        content.charges += ids
        saveTalk()
        load(in: container)
    }

    func chargeQuestion(_ id: UUID) -> ChatQuestion? {
        guard let item = awaitedCharges[id] else { return nil }
        let subject = String(localized: "\(CandidatePresentation.dayText(item.date))的\(item.title)")
        let amount = Money.display(item.amountCents, currency: item.currency)
        return ChatQuestion(
            key: .init(sourceID: id, candidateID: nil, topic: .charge),
            text: item.isIncome
                ? String(localized: "\(subject)是 \(amount)，\(item.chargeAccountName) 实际收到多少 \(item.chargeCurrency)？")
                : String(localized: "\(subject)是 \(amount)，\(item.chargeAccountName) 实际扣了多少 \(item.chargeCurrency)？"),
            options: [.init(answer: .notYet, title: String(localized: "还不知道"))], amountCurrency: item.chargeCurrency)
    }

    func chooseCharge(_ option: ChatQuestion.Option, for question: ChatQuestion, in container: ModelContainer) {
        guard option.answer == .notYet, isOpen(question) else { return }
        let id = question.key.sourceID
        content.charges.removeAll { $0 == id }
        if hint?.key == question.key { hint = nil }
        let isKept = talk.contains { if case .charge(id, _) = $0.kind { true } else { false } }
        let asked = ChatTalkLine(kind: isKept ? .question(question.text, detail: nil) : .charge(id, question.text), noteIDs: [])
        reveals.keepQuiet(asked.id.uuidString)
        setLines(talk + [asked, ChatTalkLine(kind: .reply(option.title), noteIDs: [])])
        stopComposing()
        load(in: container)
        showEnd()
    }

    /// The same change as 实际扣款 on the entry page, with the same checks.
    func saveCharge(_ cents: Int64, for question: ChatQuestion, typed: String, in container: ModelContainer) {
        let id = question.key.sourceID
        guard isOpen(question), let currency = question.amountCurrency else { return }
        do {
            let groups = try AccountStore.groups(in: container)
            var draft = try LedgerReader.loadDraft(id: id, in: container)
            draft.remapAccount(accounts: try AccountStore.load(in: container), groups: groups)
            guard let card = draft.chargeCard(in: groups), card.currency == currency else {
                throw TransactionEditError.saveFailed
            }
            draft.chargeCurrency = currency
            draft.actualChargeText = Money.formatted(cents, currency: currency)
            guard try TransactionEditor().update(id: id, draft: draft, in: container) else { return }
        } catch {
            if question.key == self.question?.key {
                hint = (question.key, error.localizedDescription)
                showEnd()
            } else {
                errorMessage = error.localizedDescription
            }
            return
        }
        recorder.input = ""
        content.charges.removeAll { $0 == id }
        keep(question, reply: typed.trimmingCharacters(in: .whitespacesAndNewlines), in: container)
    }

    // MARK: 自己填

    func fill(_ message: ChatMessage) {
        fillingNote = message.record
        fillingID = message.id
    }

    func noteFilled(in container: ModelContainer) {
        load(in: container)
        let postings = timeline.messages.first { $0.id == fillingID }?.postings ?? []
        fillingID = nil
        askCharges(of: postings, in: container)
    }

    // MARK: 选择多条

    /// From 「更多」 with nothing ticked, from a long press with that sentence.
    func startSelecting(with id: UUID? = nil) {
        guard !isTranscribing, !timeline.untranscribedIDs.isEmpty else { return }
        stopComposing()
        if isAsking { closeAsk() }
        selection = timeline.untranscribedIDs.intersection(id.map { [$0] } ?? [])
    }

    func toggle(_ id: UUID) {
        guard timeline.untranscribedIDs.contains(id) else { return }
        if selection?.remove(id) == nil { selection?.insert(id) }
    }

    func selectAll() {
        selection = selection == timeline.untranscribedIDs ? [] : timeline.untranscribedIDs
    }
}

private extension ChatTalkLine {
    var isFare: Bool { if case .fare = kind { true } else { false } }
}

private extension [Date] {
    func asked(first day: Date?) -> Date? { day.flatMap { contains($0) ? $0 : nil } ?? first }
}
