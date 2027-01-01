import Foundation
import SwiftData

/// 3.15: an untranscribed note and the replies to it, which are transcribed
/// together as one. Who replies to whom is kept in `chat.json`; a reply whose
/// original is gone or was transcribed before is an ordinary note.
enum LinkedNotes {
    /// The note each note replies to, as the chat saved it. Unreadable: none.
    static func replies(in container: ModelContainer) -> [UUID: UUID] {
        guard let store = container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url,
              let data = try? Data(contentsOf: ChatTalkStore.url(beside: store)),
              let content = ChatTalkStore.decode(data) else { return [:] }
        return content.quotes.mapValues(\.noteID)
    }

    /// The first note of the thread `id` is in, going only through `open` notes.
    static func root(of id: UUID, replies: [UUID: UUID], open: Set<UUID>) -> UUID {
        var root = id
        var seen: Set<UUID> = [id]
        while let next = replies[root], open.contains(next), seen.insert(next).inserted { root = next }
        return root
    }

    /// `ids` and every open note linked to one of them.
    static func expanded(_ ids: Set<UUID>, replies: [UUID: UUID], open: Set<UUID>) -> Set<UUID> {
        guard !replies.isEmpty else { return ids }
        let roots = Set(ids.map { root(of: $0, replies: replies, open: open) })
        return ids.union(open.filter { roots.contains(root(of: $0, replies: replies, open: open)) })
    }

    /// The thread of one stored note: the original first, then its replies in
    /// order. Just the note itself when nothing is linked, or when it is not
    /// untranscribed any more.
    static func thread(of id: UUID, replies: [UUID: UUID], in context: ModelContext) throws -> [RawEntry] {
        let notTranscribed = try context.fetch(FetchDescriptor<RawEntry>())
            .filter { $0.status == .notTranscribed || $0.status == .failed }
        guard replies[id] != nil || replies.values.contains(id) else {
            return notTranscribed.filter { $0.id == id }
        }
        let open = try notTranscribed.filter { try OtherAIImport.isUntranscribed($0, in: context) }
        let openIDs = Set(open.map(\.id))
        let first = root(of: id, replies: replies, open: openIDs)
        return sorted(open.filter { root(of: $0.id, replies: replies, open: openIDs) == first }, first: first)
    }

    static func sorted(_ notes: [RawEntry], first: UUID) -> [RawEntry] {
        notes.sorted {
            if ($0.id == first) != ($1.id == first) { return $0.id == first }
            return ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
        }
    }

    // MARK: The stored mark

    /// The replies have no records of their own. Their group is empty and names
    /// the original in `resolvedAmbiguities`, so all of them are agreed to,
    /// undone and left out together. Stored: never change the prefix.
    private static let prefix = "linked:"

    static func mark(_ original: UUID) -> [String] { [prefix + original.uuidString] }

    static func original(in group: PendingCandidateGroup) -> UUID? {
        guard group.candidateIDs.isEmpty, let mark = group.resolvedAmbiguities?.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        return UUID(uuidString: String(mark.dropFirst(prefix.count)))
    }

    /// The results of a thread belong to its first note; the others wait with it.
    static func insertFollowers(_ notes: ArraySlice<RawEntry>, of original: UUID, now: Date, in context: ModelContext) {
        for note in notes {
            let group = PendingCandidateGroup(
                parsed: ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(note), candidates: [], ambiguities: []),
                createdAt: now)
            group.resolvedAmbiguities = mark(original)
            context.insert(group)
            note.status = .needsReview
            note.errorMessage = nil
            note.transcriptionAttemptID = nil
            note.updatedAt = now
        }
    }

    /// The groups waiting with `original`, each with its note.
    static func followers(of original: UUID, in context: ModelContext) throws -> [(group: PendingCandidateGroup, note: RawEntry)] {
        let pending = CandidateGroupState.pending
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.stateRaw == pending }))
        return try notes(of: groups.filter { self.original(in: $0) == original && $0.hasNoApprovalReceipt }, in: context)
    }

    /// The groups completed by this approval of `original`.
    static func followers(of original: UUID, approvalID: UUID, in context: ModelContext) throws
        -> [(group: PendingCandidateGroup, note: RawEntry)] {
        let id: UUID? = approvalID
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.approvalID == id }))
        return try notes(of: groups.filter { self.original(in: $0) == original }, in: context)
    }

    private static func notes(of groups: [PendingCandidateGroup], in context: ModelContext) throws
        -> [(group: PendingCandidateGroup, note: RawEntry)] {
        try groups.map { group in
            let id = group.sourceRawEntryID
            let found = try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id }))
            guard found.count == 1, RawEntrySourceSnapshot(found[0]) == group.source else { throw CandidateReviewError.changed }
            return (group, found[0])
        }
    }

    /// A lasting receipt without records: the original's receipt has them.
    static func complete(_ group: PendingCandidateGroup, _ note: RawEntry, approvalID: UUID, now: Date) {
        group.approvalID = approvalID
        group.approvedAt = now
        group.approvedCandidateIDs = []
        group.postedTransactionIDs = []
        group.stateRaw = CandidateGroupState.completedWithoutPosting
        group.updatedAt = now
        note.status = .succeeded
        note.errorMessage = nil
        note.transcriptionAttemptID = nil
        note.updatedAt = now
    }
}

extension RawEntrySourceSnapshot {
    /// A reply as the AI gets it: which sentence of the thread it is about (0: the original).
    struct Reply: Equatable {
        let text: String
        let createdAt: Date
        let about: Int
    }

    /// One source for the whole thread. Its id, day and place are the original's.
    init(thread: [RawEntrySourceSnapshot], replies: [UUID: UUID]) {
        let first = thread[0]
        self.init(id: first.id, originalText: thread.map(\.originalText).joined(separator: "\n"),
                  createdAt: first.createdAt, location: first.location)
        guard thread.count > 1 else { return }
        firstText = first.originalText
        self.replies = thread.dropFirst().map { note in
            Reply(text: note.originalText, createdAt: note.createdAt,
                  about: replies[note.id].flatMap { id in thread.firstIndex { $0.id == id } } ?? 0)
        }
    }
}

extension ParsedCandidateGroup {
    /// The results of a thread, kept as the results of its first note.
    func kept(for first: RawEntrySourceSnapshot) -> ParsedCandidateGroup {
        guard source != first else { return self }
        return ParsedCandidateGroup(id: id, source: first, candidates: candidates.map { $0.quoting(first.originalText) },
                                    ambiguities: ambiguities, summary: summary)
    }
}

private extension ParsedTransactionCandidate {
    func quoting(_ text: String) -> ParsedTransactionCandidate {
        guard !text.contains(sourceExcerpt) else { return self }
        return ParsedTransactionCandidate(
            id: id, transactionDate: transactionDate, type: type, category: category,
            transactionDescription: transactionDescription, actualAmountCents: actualAmountCents,
            amountBasis: amountBasis, paymentMethod: paymentMethod, movements: movements,
            merchantOrLocation: merchantOrLocation, notes: notes,
            sourceExcerpt: String(text.unicodeScalars.prefix(4000)), ambiguities: ambiguities,
            currency: currency, secondCurrency: secondCurrency, statedCurrency: statedCurrency, currencyText: currencyText,
            statedSecondCurrency: statedSecondCurrency, secondCurrencyText: secondCurrencyText)
    }
}
