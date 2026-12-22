import Foundation
import SwiftData

/// A local workflow query, separate from the approved financial totals. IDs are
/// sets because one original may have several candidates in the same period.
struct UnfinishedWorkSummary: Equatable {
    let interval: DateInterval
    let sourceIDs: Set<UUID>
    let candidateIDs: Set<UUID>
    /// Damaged references with no usable date cannot establish a complete day.
    /// Keep them explicit rather than inventing a transaction or creation date.
    let undatedSourceIDs: Set<UUID>
    let undatedCandidateIDs: Set<UUID>

    /// How many records to mention: originals when any, otherwise candidates.
    var displayCount: Int {
        let sources = sourceIDs.union(undatedSourceIDs).count
        return sources > 0 ? sources : candidateIDs.union(undatedCandidateIDs).count
    }

    var hasUnfinishedWork: Bool {
        !sourceIDs.isEmpty || !candidateIDs.isEmpty
            || !undatedSourceIDs.isEmpty || !undatedCandidateIDs.isEmpty
    }
}

enum UnfinishedWorkReader {
    // These fixed calendar bounds are equivalent to the review validator's
    // AD era / years 1...9999 rule. Compare before asking Calendar to decode an
    // arbitrary stored date, which may be finite but far outside its range.
    private static let firstSupportedDate = LedgerTransaction.transactionCalendar.date(
        from: DateComponents(era: 1, year: 1, month: 1, day: 1))!
    private static let supportedDateEnd = LedgerTransaction.transactionCalendar.date(
        from: DateComponents(era: 1, year: 10000, month: 1, day: 1))!

    private static func isUsableDate(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite && date >= firstSupportedDate && date < supportedDateEnd
    }

    static func previousDay(in container: ModelContainer, relativeTo date: Date) throws -> UnfinishedWorkSummary {
        guard isUsableDate(date) else {
            throw FinancialSummaryDateError.invalidDate
        }
        return try load(in: container, interval: FinancialSummaryCalendar.previousDay(relativeTo: date))
    }

    /// Reads committed originals, candidate dates and durable receipts only.
    /// It does not repair storage, invoke AI, approve candidates or read balances.
    static func load(in container: ModelContainer, interval: DateInterval) throws -> UnfinishedWorkSummary {
        try validate(interval)
        return try read(in: container).summary(in: interval)
    }

    private static func validate(_ interval: DateInterval) throws {
        guard isUsableDate(interval.start), interval.end.timeIntervalSinceReferenceDate.isFinite,
              interval.end >= firstSupportedDate, interval.end <= supportedDateEnd else {
            throw FinancialSummaryDateError.invalidDate
        }
        guard interval.start < interval.end else { throw FinancialSummaryDateError.invalidRange }
    }

    /// Everything unfinished, with the dates that decide its day. 3.5: read
    /// once, then asked for each notification day.
    struct UnfinishedWork {
        fileprivate var sources: [(id: UUID, date: Date)] = []
        fileprivate var candidates: [(id: UUID, dates: [Date])] = []
        fileprivate var undatedSourceIDs: Set<UUID> = []
        fileprivate var undatedCandidateIDs: Set<UUID> = []

        func previousDay(relativeTo date: Date) throws -> UnfinishedWorkSummary {
            guard isUsableDate(date) else { throw FinancialSummaryDateError.invalidDate }
            let interval = FinancialSummaryCalendar.previousDay(relativeTo: date)
            try validate(interval)
            return summary(in: interval)
        }

        fileprivate func summary(in interval: DateInterval) -> UnfinishedWorkSummary {
            func contains(_ date: Date) -> Bool { FinancialSummaryCalendar.contains(date, in: interval) }
            return UnfinishedWorkSummary(
                interval: interval, sourceIDs: Set(sources.filter { contains($0.date) }.map(\.id)),
                candidateIDs: Set(candidates.filter { $0.dates.contains(where: contains) }.map(\.id)),
                undatedSourceIDs: undatedSourceIDs, undatedCandidateIDs: undatedCandidateIDs)
        }
    }

    static func read(in container: ModelContainer) throws -> UnfinishedWork {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var originals = FetchDescriptor<RawEntry>()
        var groupsDescriptor = FetchDescriptor<PendingCandidateGroup>()
        var candidatesDescriptor = FetchDescriptor<PendingTransactionCandidate>()
        originals.includePendingChanges = false
        groupsDescriptor.includePendingChanges = false
        candidatesDescriptor.includePendingChanges = false
        let entries = try context.fetch(originals)
        let groups = try context.fetch(groupsDescriptor)
        let candidates = try context.fetch(candidatesDescriptor)
        let entriesByID = Dictionary(grouping: entries, by: \.id)
        let groupsByID = Dictionary(grouping: groups, by: \.id)
        let groupsBySource = Dictionary(grouping: groups, by: \.sourceRawEntryID)

        func completed(_ group: PendingCandidateGroup) -> Bool {
            guard group.hasValidCompletionReceipt,
                  groupsBySource[group.sourceRawEntryID]?.count == 1 else { return false }
            let sources = entriesByID[group.sourceRawEntryID] ?? []
            // Independently deleted originals do not revoke durable approval.
            return sources.isEmpty || (sources.count == 1 && sources.first.map {
                RawEntrySourceSnapshot($0) == group.source
            } == true)
        }

        func coveredByReceipt(_ candidate: PendingTransactionCandidate) -> Bool {
            guard let matches = groupsByID[candidate.groupID], matches.count == 1,
                  let group = matches.first, completed(group),
                  group.sourceRawEntryID == candidate.sourceRawEntryID else { return false }
            return group.approvedCandidateIDs?.contains(candidate.id) == true
        }

        let unfinishedCandidates = candidates.filter { !coveredByReceipt($0) }
        let sourcesWithUnfinishedCandidates = Set(unfinishedCandidates.map(\.sourceRawEntryID))
        let groupsWithUnfinishedCandidates = Set(unfinishedCandidates.map(\.groupID))
        var work = UnfinishedWork()

        func includeSource(_ id: UUID, date: Date) {
            if isUsableDate(date) { work.sources.append((id, date)) }
            else { work.undatedSourceIDs.insert(id) }
        }

        for entry in entries {
            let matchingGroups = groupsBySource[entry.id] ?? []
            let isComplete = matchingGroups.count == 1 && matchingGroups.first.map { group in
                completed(group) && !groupsWithUnfinishedCandidates.contains(group.id)
                    && !sourcesWithUnfinishedCandidates.contains(entry.id)
            } == true
            // A legacy succeeded flag or historical ledger reference is not an
            // approval receipt, including when that referenced row is missing.
            if !isComplete { includeSource(entry.id, date: LedgerClock.wall(entry.createdAt)) }
        }

        for group in groups where !completed(group) || groupsWithUnfinishedCandidates.contains(group.id)
            || sourcesWithUnfinishedCandidates.contains(group.sourceRawEntryID) {
            // The snapshot remains available when the original is missing.
            includeSource(group.sourceRawEntryID, date: LedgerClock.wall(group.sourceCreatedAt))
        }

        for candidate in unfinishedCandidates {
            if let date = candidate.transactionDate, isUsableDate(date) {
                work.candidates.append((candidate.id, [date]))
                continue
            }
            // Unknown dates use only actual source timestamps. Check all retained
            // evidence in a conflicting relationship instead of choosing a side.
            let sourceDates = (entriesByID[candidate.sourceRawEntryID] ?? []).map(\.createdAt)
                + (groupsByID[candidate.groupID] ?? []).map(\.sourceCreatedAt)
                + (groupsBySource[candidate.sourceRawEntryID] ?? []).map(\.sourceCreatedAt)
            let usableDates = sourceDates.map(LedgerClock.wall).filter { isUsableDate($0) }
            if usableDates.isEmpty { work.undatedCandidateIDs.insert(candidate.id) }
            else { work.candidates.append((candidate.id, usableDates)) }
        }
        return work
    }
}
