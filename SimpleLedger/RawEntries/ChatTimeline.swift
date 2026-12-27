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
    /// Account changes that differ from the personal amount, one line each.
    let movements: [String]
}

/// One original and what became of it.
struct ChatMessage: Identifiable, Equatable {
    let record: RawEntryHistoryRecord
    /// Its posted records still in the ledger, in posting order.
    var postings: [ChatPosting] = []
    var approvedAt: Date?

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
    /// What was said about transcribing, oldest first.
    var talk: [ChatTalkLine] = []

    enum Item: Identifiable, Equatable {
        case day(Date)
        case message(ChatMessage)
        case talk(ChatTalkLine)
        /// "已记 N 笔" under the last of the originals approved together.
        case posted(id: UUID, postings: [ChatPosting])
        case card

        var id: String {
            switch self {
            case .day(let day): "day-\(day.timeIntervalSinceReferenceDate)"
            case .message(let message): message.id.uuidString
            case .talk(let line): line.id.uuidString
            case .posted(let id, _): "posted-\(id)"
            case .card: "card"
            }
        }
    }

    /// Originals approved by one tap have receipts moments apart.
    static let sameApproval: TimeInterval = 3

    /// The card follows the newest original it is about, or the line of the
    /// talk that brought its results; when neither is loaded, it closes the
    /// list so it is never out of reach.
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
        var lines = talk[...]
        for message in messages {
            while let line = lines.first, line.date < message.record.createdAt {
                add(.talk(line), id: line.id, at: line.date)
                lines.removeFirst()
            }
            add(.message(message), id: message.id, at: message.record.createdAt)
        }
        for line in lines { add(.talk(line), id: line.id, at: line.date) }
        if day == nil { items.append(.day(today)) }
        return items + results.last
    }

    /// "已记 N 笔" and the card, by the message or line they come after.
    private func resultItems() -> (after: [UUID: [Item]], last: [Item]) {
        func place(_ ids: Set<UUID>) -> UUID? {
            talk.last { $0.bringsResults && !$0.noteIDs.isDisjoint(with: ids) }?.id
        }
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
        guard !pendingIDs.isEmpty else { return (after, []) }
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

    static func load(limit: Int, in container: ModelContainer) throws -> ChatTimeline {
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
        return ChatTimeline(messages: messages, hasOlder: found.count > limit,
                            untranscribedIDs: try untranscribed(in: context),
                            pendingIDs: pending.map(\.sourceRawEntryID))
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
            guard record.hasValidCompletionReceipt, let group = groupsBySource[record.id] else {
                // A pre-receipt record has only its transactions to go by.
                let old = linked.filter { $0.sourceRawEntryID == record.id }.sorted { $0.createdAt < $1.createdAt }
                return ChatMessage(record: record, postings: record.candidateGroupID != nil ? []
                                   : old.map { posting($0, names: names, currencies: currencies) })
            }
            return ChatMessage(record: record, postings: (group.postedTransactionIDs ?? []).compactMap { postings[$0] },
                               approvedAt: group.approvedAt)
        }
    }

    /// The status of every original is needed, but only those not transcribed
    /// yet (normally a handful) are looked at closely.
    private static func untranscribed(in context: ModelContext) throws -> Set<UUID> {
        var all = FetchDescriptor<RawEntry>()
        all.propertiesToFetch = [\.id, \.status]
        all.includePendingChanges = false
        let entries = try context.fetch(all).filter { $0.status == .notTranscribed || $0.status == .failed }
        guard !entries.isEmpty else { return [] }
        let ids = entries.map(\.id), optionalIDs: [UUID?] = ids
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let candidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>(
            predicate: #Predicate { ids.contains($0.sourceRawEntryID) }))
        let linked = try context.fetch(FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { optionalIDs.contains($0.sourceRawEntryID) }))
        return Set(RawEntryHistoryReader.records(entries, groups: groups, candidates: candidates,
                                                 linkedSources: Set(linked.compactMap(\.sourceRawEntryID)))
            .filter(\.canTranscribe).map(\.id))
    }

    static func posting(_ record: LedgerTransaction, names: [UUID: String], currencies: [UUID: String]) -> ChatPosting {
        let code = record.currencyCode
        let values = try? record.readFinancials()
        let actual = record.actualAmountCents
        let cents = actual ?? record.amountCents
        var movements: [String] = []
        if let values, actual == 0 || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
            movements = values.movements.map { movement in
                let sign = movement.deltaCents < 0 ? "−" : (movement.deltaCents > 0 ? "+" : "")
                let currency = currencies[movement.accountID] ?? CurrencyTable.legacyCode
                return "\(names[movement.accountID] ?? String(localized: "账户不可用")) \(sign)\(currency) \(Money.unsignedGrouped(movement.deltaCents, currency: currency))"
            }
        }
        let parts = [CandidatePresentation.dayText(record.transactionDate)]
            + LedgerPresentation.detailParts(for: record, accountNames: names)
            + (record.isAwaitingAmount ? [String(localized: "待补充")] : [])
            + (LedgerPresentation.financialStatusText(for: record).map { [$0] } ?? [])
        return ChatPosting(id: record.id, title: record.transactionDescription, subtitle: parts.joined(separator: AppText.comma),
                           currency: code, number: ((actual ?? 0) > 0 ? "+" : "") + Money.unsignedGrouped(cents, currency: code),
                           isIncome: (actual ?? 0) > 0, movements: movements)
    }
}
