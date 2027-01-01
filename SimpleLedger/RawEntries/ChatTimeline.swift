import Foundation
import SwiftData

/// One posted record as the chat shows it.
struct ChatPosting: Identifiable, Equatable {
    let id: UUID
    let title: String
    let subtitle: String
    /// The shown amount ("SGD" and "9.50"); income keeps its "+".
    let currency: String
    let number: String
    let isIncome: Bool
    /// What happens to the accounts when that differs from the personal amount.
    let movements: [String]
    /// 外币付款 whose actual charge is not filled in yet.
    var isAwaitingCharge = false
    /// Any amount still to fill in, also one end of a 兑换／转账.
    var isAwaiting = false
}

/// One original and what became of it.
struct ChatMessage: Identifiable, Equatable {
    let record: RawEntryHistoryRecord
    /// Its posted records still in the ledger, in posting order.
    var postings: [ChatPosting] = []
    var approvedAt: Date?
    /// 3.15: a reply whose records are those of its original.
    var isLinked = false

    var id: UUID { record.id }
    /// Solid bubble: transcribing would include it (or is working on it).
    var isUntranscribed: Bool { record.filter == .untranscribed }
    var failure: String? { record.status == .failed ? AppText.display(record.errorMessage) : nil }
}

/// The loaded part of the chat, oldest first.
struct ChatTimeline {
    var messages: [ChatMessage] = []
    var hasOlder = false
    /// Every original "转录 N 条" would send, loaded or not.
    var untranscribedIDs: Set<UUID> = []
    /// Every original with results waiting for 同意, oldest first.
    var pendingIDs: [UUID] = []
    /// Every original there is, loaded or not.
    var noteIDs: Set<UUID> = []
    /// What was said between the notes, oldest first.
    var talk: [ChatTalkLine] = []
    /// The line whose choices or buttons can still be used.
    var openLineID: UUID?
    /// What is still to be asked before the results are shown for 同意.
    var question: ChatQuestion?
    /// The transport fare that is asked now, at the place of its line.
    var fare: ChatQuestion?
    /// Records made with 「＋」 that are still in the ledger.
    var recorded: [UUID: ChatPosting] = [:]

    enum Item: Identifiable, Equatable {
        case day(Date)
        case message(ChatMessage)
        case talk(ChatTalkLine)
        /// "已记 N 笔" under the last of the originals approved together.
        case posted(id: UUID, postings: [ChatPosting])
        case question(ChatQuestion)
        case card

        var id: String {
            switch self {
            case .day(let day): "day-\(day.timeIntervalSinceReferenceDate)"
            case .message(let message): message.id.uuidString
            case .talk(let line): line.id.uuidString
            case .posted(let id, _): "posted-\(id)"
            case .question(let question): "question-\(question.key.hashValue)"
            case .card: "card"
            }
        }
    }

    /// Originals approved by one tap have receipts moments apart.
    static let sameApproval: TimeInterval = 3

    /// The card follows the newest original it is about, or the line of the
    /// talk that brought its results; when neither is loaded, it closes the
    /// list so it is never out of reach. While something is still asked, the
    /// question is at the end instead of the card.
    func items(today: Date = LedgerClock.today) -> [Item] {
        let results = resultItems()
        var items: [Item] = []
        var day: Date?
        func add(_ item: Item, id: UUID, at date: Date) {
            let itemDay = LedgerClock.day(of: date)
            if itemDay != day {
                items.append(.day(itemDay))
                day = itemDay
            }
            items.append(item)
            items += results.after[id] ?? []
        }
        // Lines older than what is loaded come with their notes.
        let start = hasOlder ? messages.first?.record.createdAt : nil
        var lines = talk.drop { line in start.map { line.date < $0 } ?? false }
        func add(_ line: ChatTalkLine) {
            if case .fare(let day) = line.kind {
                if let fare, fare.key.detail == day { add(.question(fare), id: line.id, at: line.date) }
                return
            }
            guard case .recorded(let ids) = line.kind else { return add(.talk(line), id: line.id, at: line.date) }
            let postings = ids.compactMap { recorded[$0] }
            if !postings.isEmpty { add(.posted(id: line.id, postings: postings), id: line.id, at: line.date) }
        }
        for message in messages {
            while let line = lines.first, line.date < message.record.createdAt {
                add(line)
                lines.removeFirst()
            }
            add(.message(message), id: message.id, at: message.record.createdAt)
        }
        lines.forEach(add)
        if day == nil { items.append(.day(today)) }
        items += results.last
        if let question { items.insert(.question(question), at: place(ofQuestionIn: items)) }
        return items
    }

    /// The end, but above 「怎么转录？」 when that was opened later.
    private func place(ofQuestionIn items: [Item]) -> Int {
        guard let last = items.lastIndex(where: { item in
            switch item {
            case .talk(let line): line.bringsResults
            case .message, .posted, .card: true
            case .day, .question: false
            }
        }), let open = items.lastIndex(where: { item in
            guard case .talk(let line) = item, line.id == openLineID else { return false }
            return line.kind == .ask || line.kind == .copied || line.kind == .noKey
        }), last < open else { return items.count }
        return last + 1
    }

    /// "已记 N 笔" and the card, by the message or line they come after.
    private func resultItems() -> (after: [UUID: [Item]], last: [Item]) {
        var lineOfNote: [UUID: Int] = [:]
        for (index, line) in talk.enumerated() where line.bringsResults {
            for id in line.noteIDs { lineOfNote[id] = index }
        }
        func place(_ ids: Set<UUID>) -> UUID? { ids.compactMap { lineOfNote[$0] }.max().map { talk[$0].id } }
        var after: [UUID: [Item]] = [:]
        var batch: [ChatPosting] = [], batchIDs: Set<UUID> = []
        for (index, message) in messages.enumerated() {
            batch += message.postings
            batchIDs.insert(message.id)
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            if !Self.approvedTogether(message, next) {
                if !batch.isEmpty {
                    after[place(batchIDs) ?? message.id, default: []].append(.posted(id: message.id, postings: batch))
                }
                batch = []
                batchIDs = []
            }
        }
        guard !pendingIDs.isEmpty, question == nil else { return (after, []) }
        guard let place = place(Set(pendingIDs)) ?? messages.last(where: { pendingIDs.contains($0.id) })?.id else {
            return (after, [.card])
        }
        after[place, default: []].append(.card)
        return (after, [])
    }

    /// The items of one day.
    struct Section: Identifiable, Equatable {
        let id: Date
        var items: [Item]
    }

    func sections(today: Date = LedgerClock.today) -> [Section] {
        var sections: [Section] = []
        for item in items(today: today) {
            if case .day(let day) = item {
                sections.append(Section(id: day, items: [item]))
            } else {
                sections[sections.count - 1].items.append(item)
            }
        }
        return sections
    }

    private static func approvedTogether(_ message: ChatMessage, _ next: ChatMessage?) -> Bool {
        guard let approved = message.approvedAt, let nextApproved = next?.approvedAt else { return false }
        return abs(approved.timeIntervalSince(nextApproved)) < sameApproval
    }
}

/// Reads the newest `limit` originals with their results. Read-only.
enum ChatTimelineReader {
    static let pageSize = 40

    static func load(limit: Int, talk: [ChatTalkLine] = [], in container: ModelContainer) throws -> ChatTimeline {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var page = FetchDescriptor<RawEntry>(sortBy: [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.id)])
        page.fetchLimit = limit + 1
        page.includePendingChanges = false
        let found = try context.fetch(page)
        let messages = try messages(found.prefix(limit).reversed(), in: context, container: container)

        let pendingState = CandidateGroupState.pending
        let pending = try context.fetch(FetchDescriptor<PendingCandidateGroup>(
            predicate: #Predicate { $0.stateRaw == pendingState }, sortBy: [SortDescriptor(\.sourceCreatedAt)]))
        let notes = try notes(in: context)
        var timeline = ChatTimeline(messages: messages, hasOlder: found.count > limit,
                                    untranscribedIDs: notes.untranscribed, pendingIDs: withoutReplies(pending),
                                    noteIDs: notes.all, talk: talk)
        try readRecorded(of: &timeline, in: context, container: container)
        return timeline
    }

    /// Replies wait with their original; only one left alone is shown itself.
    private static func withoutReplies(_ pending: [PendingCandidateGroup]) -> [UUID] {
        let ids = Set(pending.map(\.sourceRawEntryID))
        return pending.filter { group in LinkedNotes.original(in: group).map { !ids.contains($0) } ?? true }
            .map(\.sourceRawEntryID)
    }

    /// Puts the page before the oldest loaded original in front. Only that
    /// page is read, however much is loaded already.
    static func addOlder(to timeline: inout ChatTimeline, in container: ModelContainer) throws {
        guard let oldest = timeline.messages.first?.record.createdAt else { return }
        // Originals saved at the very same instant may be split between pages.
        let loaded = timeline.messages.prefix { $0.record.createdAt == oldest }.map(\.id)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var page = FetchDescriptor<RawEntry>(
            predicate: #Predicate { $0.createdAt < oldest || ($0.createdAt == oldest && !loaded.contains($0.id)) },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.id)])
        page.fetchLimit = pageSize + 1
        page.includePendingChanges = false
        let found = try context.fetch(page)
        timeline.messages = try messages(found.prefix(pageSize).reversed(), in: context, container: container)
            + timeline.messages
        timeline.hasOlder = found.count > pageSize
        try readRecorded(of: &timeline, in: context, container: container)
    }

    /// The records made with 「＋」 within the loaded part, as they are now:
    /// changed in the ledger → changed here, deleted there → gone here.
    private static func readRecorded(of timeline: inout ChatTimeline, in context: ModelContext,
                                     container: ModelContainer) throws {
        let start = timeline.hasOlder ? timeline.messages.first?.record.createdAt : nil
        let ids = timeline.talk.reversed().prefix { line in start.map { line.date >= $0 } ?? true }.flatMap { line in
            if case .recorded(let ids) = line.kind { ids } else { [UUID]() }
        }.filter { timeline.recorded[$0] == nil }
        guard !ids.isEmpty else { return }
        let found = try context.fetch(FetchDescriptor<LedgerTransaction>(predicate: #Predicate { ids.contains($0.id) }))
        let names = try AccountStore.names(in: container)
        let currencies = try AccountStore.currencies(in: container)
        for record in found { timeline.recorded[record.id] = posting(record, names: names, currencies: currencies) }
    }

    private static func messages(_ entries: [RawEntry], in context: ModelContext,
                                 container: ModelContainer) throws -> [ChatMessage] {
        let ids = entries.map(\.id)

        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let candidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let optionalIDs: [UUID?] = ids
        let linked = try context.fetch(FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { optionalIDs.contains($0.sourceRawEntryID) }))
        let records = RawEntryHistoryReader.records(entries, groups: groups, candidates: candidates,
                                                    linkedSources: Set(linked.compactMap(\.sourceRawEntryID)))

        let postedIDs = groups.flatMap { $0.postedTransactionIDs ?? [] }
        let posted = try context.fetch(FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { postedIDs.contains($0.id) }))
        let names = try AccountStore.names(in: container)
        let currencies = try AccountStore.currencies(in: container)
        let postings = Dictionary(posted.map { ($0.id, posting($0, names: names, currencies: currencies)) },
                                  uniquingKeysWith: { first, _ in first })
        let groupsBySource = Dictionary(groups.map { ($0.sourceRawEntryID, $0) }, uniquingKeysWith: { first, _ in first })
        return records.map { record in
            let isLinked = groupsBySource[record.id].map { LinkedNotes.original(in: $0) != nil } ?? false
            guard record.hasValidCompletionReceipt, let group = groupsBySource[record.id] else {
                // A pre-receipt record has only its transactions to go by.
                let old = linked.filter { $0.sourceRawEntryID == record.id }.sorted { $0.createdAt < $1.createdAt }
                return ChatMessage(record: record, postings: record.candidateGroupID != nil ? []
                                   : old.map { posting($0, names: names, currencies: currencies) }, isLinked: isLinked)
            }
            return ChatMessage(record: record, postings: (group.postedTransactionIDs ?? []).compactMap { postings[$0] },
                               approvedAt: group.approvedAt, isLinked: isLinked)
        }
    }

    /// The status of every original is needed, but only those not transcribed
    /// yet (normally a handful) are looked at closely.
    private static func notes(in context: ModelContext) throws -> (all: Set<UUID>, untranscribed: Set<UUID>) {
        var all = FetchDescriptor<RawEntry>()
        all.propertiesToFetch = [\.id, \.status]
        all.includePendingChanges = false
        let every = try context.fetch(all)
        let allIDs = Set(every.map(\.id))
        let entries = every.filter { $0.status == .notTranscribed || $0.status == .failed }
        guard !entries.isEmpty else { return (allIDs, []) }
        let ids = entries.map(\.id), optionalIDs: [UUID?] = ids
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let candidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let linked = try context.fetch(FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { optionalIDs.contains($0.sourceRawEntryID) }))
        return (allIDs, Set(RawEntryHistoryReader.records(entries, groups: groups, candidates: candidates,
                                                          linkedSources: Set(linked.compactMap(\.sourceRawEntryID)))
            .filter(\.canTranscribe).map(\.id)))
    }

    /// "正餐", "食堂", "DBS".
    static func details(of record: LedgerTransaction, values: TransactionFinancials?, names: [UUID: String],
                        showsCategory: Bool = true) -> [String] {
        var details = LedgerPresentation.detailParts(for: record, accountNames: names, showsCategory: showsCategory)
        // Not yet charged: the account itself says more than "账户支付".
        if record.isAwaitingAmount, record.type != .internalTransfer, let account = values?.crossCurrencyAccountID,
           let index = details.firstIndex(where: { $0 == LedgerPresentation.paymentText(for: record) }) {
            details[index] = names[account] ?? String(localized: "账户不可用")
        }
        return details
    }

    /// The ledger (Beta 版) shows the day in its headers instead.
    static func posting(_ record: LedgerTransaction, names: [UUID: String], currencies: [UUID: String],
                        showsDay: Bool = true, showsCategory: Bool = true) -> ChatPosting {
        let code = record.currencyCode
        let values = try? record.readFinancials()
        let actual = record.actualAmountCents
        var cents = actual ?? record.amountCents
        var amountCurrency = code
        var movements: [String] = []
        let details = details(of: record, values: values, names: names, showsCategory: showsCategory)
        if let values, actual == 0 || record.isAwaitingAmount
            || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
            var changes = values.movements.map { movement in
                ChatMovementText.Change(account: names[movement.accountID] ?? String(localized: "账户不可用"),
                                        cents: movement.deltaCents,
                                        currency: currencies[movement.accountID] ?? CurrencyTable.legacyCode)
            }
            if record.isAwaitingAmount, let cross = values.crossCurrencyAccountID {
                changes.append(.init(account: names[cross] ?? String(localized: "账户不可用"), cents: nil,
                                     currency: currencies[cross] ?? CurrencyTable.legacyCode))
            }
            // A 兑换／转账 shows what moved; the personal amount is always 0.
            if record.type == .internalTransfer, let known = changes.first(where: { $0.cents != nil }) {
                cents = known.cents ?? 0
                amountCurrency = known.currency
            }
            movements = ChatMovementText.lines(changes, type: record.type, actual: actual)
        }
        let parts = (showsDay ? [CandidatePresentation.dayText(record.transactionDate)] : [])
            + details
            + (record.isAwaitingAmount ? [String(localized: "待补充")] : [])
            + (LedgerPresentation.financialStatusText(for: record).map { [$0] } ?? [])
        return ChatPosting(id: record.id, title: record.transactionDescription, subtitle: parts.joined(separator: AppText.comma),
                           currency: amountCurrency,
                           number: ((actual ?? 0) > 0 ? "+" : "") + Money.unsignedGrouped(cents, currency: amountCurrency),
                           isIncome: (actual ?? 0) > 0, movements: movements,
                           isAwaitingCharge: record.isAwaitingCharge,
                           isAwaiting: record.isAwaitingAmount)
    }
}
