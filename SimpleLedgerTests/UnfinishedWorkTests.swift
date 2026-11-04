import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct UnfinishedWorkTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, RawEntry.self, LedgerTransaction.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private var yesterday: DateInterval {
        FinancialSummaryCalendar.previousDay(relativeTo: date("2026-11-04T09:00:00+08:00"))
    }

    private func candidate(source: RawEntrySourceSnapshot, date: Date?) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(id: UUID(), transactionDate: date, type: .personalExpense,
            category: .meal, transactionDescription: "午饭", actualAmountCents: -580,
            amountBasis: .sgd, paymentMethod: nil, movements: [], merchantOrLocation: nil,
            notes: nil, sourceExcerpt: source.originalText, ambiguities: date == nil ? ["日期待补充"] : [])
    }

    private func insertGroup(sourceDate: Date, candidateDates: [Date?], in store: ModelContainer,
                             saveOriginal: Bool = true) throws -> (UUID, UUID, [UUID]) {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let original = RawEntry(originalText: "午饭5.80", createdAt: sourceDate, status: .needsReview)
        let source = RawEntrySourceSnapshot(original)
        let parsed = ParsedCandidateGroup(id: UUID(), source: source,
            candidates: candidateDates.map { candidate(source: source, date: $0) }, ambiguities: [])
        let group = PendingCandidateGroup(parsed: parsed)
        if saveOriginal { context.insert(original) }
        context.insert(group)
        for (position, value) in parsed.candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: value, groupID: group.id,
                sourceRawEntryID: source.id, position: position))
        }
        try context.save()
        return (source.id, group.id, parsed.candidates.map(\.id))
    }

    @Test func allUnapprovedOriginalStatesUseSingaporeHalfOpenCreationDay() throws {
        let store = try container()
        let context = ModelContext(store)
        var expected: Set<UUID> = []
        for state in RawEntryStatus.allCases {
            let entry = RawEntry(originalText: "保留原文", createdAt: yesterday.start,
                status: state, linkedTransactionIDs: state == .succeeded ? [UUID()] : [])
            context.insert(entry)
            expected.insert(entry.id)
        }
        context.insert(RawEntry(originalText: "前一天", createdAt: yesterday.start.addingTimeInterval(-0.001)))
        context.insert(RawEntry(originalText: "今天零点", createdAt: yesterday.end))
        try context.save()
        let summary = try UnfinishedWorkReader.previousDay(in: store, relativeTo: date("2026-11-04T01:00:00Z"))
        #expect(summary.interval == yesterday)
        #expect(summary.sourceIDs == expected)
        #expect(summary.candidateIDs.isEmpty)
        #expect(summary.hasUnfinishedWork)
    }

    @Test func candidateDateAndOriginalCreationDateIndependentlyKeepDayUnfinished() throws {
        let store = try container()
        let (oldSource, _, oldCandidates) = try insertGroup(sourceDate: yesterday.start.addingTimeInterval(-86_400),
            candidateDates: [yesterday.start, yesterday.end, yesterday.start.addingTimeInterval(-1)], in: store)
        let (newSource, _, newCandidates) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [yesterday.end], in: store)
        let summary = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(summary.sourceIDs == [newSource])
        #expect(!summary.sourceIDs.contains(oldSource))
        #expect(summary.candidateIDs == [oldCandidates[0]])
        #expect(!summary.candidateIDs.contains(newCandidates[0]))
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func unknownCandidateDateUsesRetainedSnapshotWhenOriginalIsMissing() throws {
        let store = try container()
        let (source, _, candidates) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [nil], in: store, saveOriginal: false)
        _ = try insertGroup(sourceDate: yesterday.end, candidateDates: [nil], in: store, saveOriginal: false)
        let summary = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(summary.sourceIDs == [source])
        #expect(summary.candidateIDs == Set(candidates))
        #expect(summary.undatedCandidateIDs.isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @Test func approvalAndExplicitEmptyCompletionClearWorkWithoutDependingOnLiveLedger() throws {
        let store = try container()
        let (_, groupID, _) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [yesterday.start, yesterday.start], in: store)
        let (_, emptyGroupID, _) = try insertGroup(sourceDate: yesterday.start, candidateDates: [], in: store)
        #expect(try UnfinishedWorkReader.load(in: store, interval: yesterday).hasUnfinishedWork)
        let review = CandidateReviewStore()
        for id in [groupID, emptyGroupID] {
            let request = try review.prepareApproval(groupID: id, expectedRevision: 0, in: store)
            _ = try review.approve(request, in: store)
        }
        let before = try FinancialSummaryReader.previousDay(in: store, relativeTo: yesterday.end)
        #expect(before.expenseTransactionCount == 2)
        #expect(before.expenseCents == 1160)
        for _ in 0..<3 {
            #expect(try !UnfinishedWorkReader.load(in: store, interval: yesterday).hasUnfinishedWork)
        }
        let context = ModelContext(store)
        for entry in try context.fetch(FetchDescriptor<RawEntry>()) { context.delete(entry) }
        for entry in try context.fetch(FetchDescriptor<LedgerTransaction>()) { context.delete(entry) }
        try context.save()
        #expect(try !UnfinishedWorkReader.load(in: store, interval: yesterday).hasUnfinishedWork)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func damagedCandidateFieldsDoNotHideDateOrBreakUnrelatedPeriod() throws {
        let store = try container()
        let (_, _, ids) = try insertGroup(sourceDate: yesterday.start, candidateDates: [yesterday.start], in: store)
        let context = ModelContext(store)
        let row = try #require(try context.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        row.movementCount = 100
        row.typeRaw = "futureFormat"
        row.formatVersion = 999
        try context.save()
        let selected = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(selected.candidateIDs == Set(ids))
        #expect(selected.hasUnfinishedWork)
        let tomorrow = DateInterval(start: yesterday.end, duration: 86_400)
        #expect(try !UnfinishedWorkReader.load(in: store, interval: tomorrow).hasUnfinishedWork)
        #expect(try ModelContext(store).fetch(FetchDescriptor<PendingTransactionCandidate>()).first?.movementCount == 100)
    }

    @Test func orphanCandidatesUseKnownDateOrOriginalAndExposeCompletelyUndatedWork() throws {
        let store = try container()
        let context = ModelContext(store)
        let original = RawEntry(originalText: "失去组引用", createdAt: yesterday.start)
        context.insert(original)
        let source = RawEntrySourceSnapshot(original)
        let known = PendingTransactionCandidate(parsed: candidate(source: source, date: yesterday.start),
            groupID: UUID(), sourceRawEntryID: UUID(), position: 0)
        let fallback = PendingTransactionCandidate(parsed: candidate(source: source, date: nil),
            groupID: UUID(), sourceRawEntryID: original.id, position: 0)
        let undated = PendingTransactionCandidate(parsed: candidate(source: source, date: nil),
            groupID: UUID(), sourceRawEntryID: UUID(), position: 0)
        context.insert(known)
        context.insert(fallback)
        context.insert(undated)
        try context.save()
        let summary = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(summary.sourceIDs == [original.id])
        #expect(summary.candidateIDs == [known.id, fallback.id])
        #expect(summary.undatedCandidateIDs == [undated.id])
        #expect(summary.hasUnfinishedWork)
    }

    @Test func partialReceiptAndUnmappedExtraCandidateNeverImplyCompleteProcessing() throws {
        let store = try container()
        let (partialSource, partialID, _) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [], in: store)
        let (approvedSource, approvedID, _) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [yesterday.start], in: store)
        let review = CandidateReviewStore()
        _ = try review.approve(review.prepareApproval(groupID: approvedID, expectedRevision: 0, in: store), in: store)
        let context = ModelContext(store)
        let partial = try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>()).first { $0.id == partialID })
        partial.approvalID = UUID()
        partial.stateRaw = "approved"
        let approved = try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>()).first { $0.id == approvedID })
        let extra = PendingTransactionCandidate(parsed: candidate(source: approved.source, date: yesterday.start),
            groupID: approved.id, sourceRawEntryID: approved.sourceRawEntryID, position: 100)
        context.insert(extra)
        try context.save()
        let summary = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(summary.sourceIDs == [partialSource, approvedSource])
        #expect(summary.candidateIDs == [extra.id])
        #expect(approved.hasValidCompletionReceipt)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func queriesIgnoreExternalUnsavedChangesAndNeverSaveOrRollbackThem() throws {
        let store = try container()
        let (_, groupID, _) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [yesterday.start], in: store)
        let before = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        let draft = ModelContext(store)
        draft.autosaveEnabled = false
        for row in try draft.fetch(FetchDescriptor<PendingTransactionCandidate>()) { row.transactionDate = yesterday.end }
        let group = try #require(try draft.fetch(FetchDescriptor<PendingCandidateGroup>()).first { $0.id == groupID })
        group.stateRaw = "completedWithoutPosting"
        draft.insert(RawEntry(originalText: "未保存原文", createdAt: yesterday.start))
        #expect(try UnfinishedWorkReader.load(in: store, interval: yesterday) == before)
        #expect(draft.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        draft.rollback()
    }

    @Test func mismatchedOrphanUsesBothRetainedSourcesAfterOriginalDeletion() throws {
        let store = try container()
        let (olderSource, olderGroup, _) = try insertGroup(sourceDate: yesterday.start.addingTimeInterval(-86_400),
            candidateDates: [], in: store)
        let (completedSource, completedGroup, _) = try insertGroup(sourceDate: yesterday.start,
            candidateDates: [], in: store)
        let review = CandidateReviewStore()
        _ = try review.approve(review.prepareApproval(groupID: completedGroup, expectedRevision: 0, in: store), in: store)
        let context = ModelContext(store)
        let completed = try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>()).first {
            $0.id == completedGroup
        })
        let original = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first {
            $0.id == completedSource
        })
        context.delete(original)
        // Conflicting references retain both timestamps as evidence. The group
        // reference alone points outside yesterday; the source snapshot does not.
        let orphan = PendingTransactionCandidate(parsed: candidate(source: completed.source, date: nil),
            groupID: olderGroup, sourceRawEntryID: completedSource, position: 0)
        context.insert(orphan)
        try context.save()
        let result = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(result.sourceIDs == [completedSource])
        #expect(!result.sourceIDs.contains(olderSource))
        #expect(result.candidateIDs == [orphan.id])
        #expect(result.undatedCandidateIDs.isEmpty)
        #expect(result.hasUnfinishedWork)
        #expect(completed.hasValidCompletionReceipt)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func persistentQueryRemainsDeterministicAcrossDiskReopensAndYearBoundary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("unfinished.store")
        let reference = date("2027-01-01T08:00:00+08:00")
        let interval = FinancialSummaryCalendar.previousDay(relativeTo: reference)
        let expected: UnfinishedWorkSummary = try autoreleasepool {
            let store = try container(at: url)
            _ = try insertGroup(sourceDate: interval.start, candidateDates: [nil, interval.start, interval.end], in: store)
            return try UnfinishedWorkReader.previousDay(in: store, relativeTo: reference)
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let store = try container(at: url)
                let result = try UnfinishedWorkReader.previousDay(in: store, relativeTo: reference)
                #expect(result == expected)
                #expect(result.sourceIDs.count == 1)
                #expect(result.candidateIDs.count == 2)
                #expect(result.interval.start == date("2026-12-31T00:00:00+08:00"))
                #expect(result.interval.end == date("2027-01-01T00:00:00+08:00"))
                #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            }
        }
    }

    @Test func emptyStoreIsCompleteAndEmptyIntervalIsRejected() throws {
        let store = try container()
        #expect(try !UnfinishedWorkReader.load(in: store, interval: yesterday).hasUnfinishedWork)
        #expect(throws: FinancialSummaryDateError.invalidRange) {
            try UnfinishedWorkReader.load(in: store, interval: DateInterval(start: yesterday.start, duration: 0))
        }
    }

    @Test func unsupportedStoredDatesRemainUndatedAndExtremeQueryDateIsRejected() throws {
        let store = try container()
        let context = ModelContext(store)
        let unsupported = try #require(LedgerTransaction.transactionCalendar.date(
            from: DateComponents(era: 1, year: 10000, month: 1, day: 1)))
        let original = RawEntry(originalText: "日期异常保留", createdAt: unsupported)
        let orphan = PendingTransactionCandidate(parsed: candidate(source: RawEntrySourceSnapshot(original), date: unsupported),
            groupID: UUID(), sourceRawEntryID: UUID(), position: 0)
        context.insert(original)
        context.insert(orphan)
        try context.save()
        let summary = try UnfinishedWorkReader.load(in: store, interval: yesterday)
        #expect(summary.sourceIDs.isEmpty)
        #expect(summary.candidateIDs.isEmpty)
        #expect(summary.undatedSourceIDs == [original.id])
        #expect(summary.undatedCandidateIDs == [orphan.id])
        #expect(summary.hasUnfinishedWork)
        #expect(throws: FinancialSummaryDateError.invalidDate) {
            try UnfinishedWorkReader.previousDay(in: store,
                relativeTo: Date(timeIntervalSinceReferenceDate: Double.greatestFiniteMagnitude))
        }
        #expect(throws: FinancialSummaryDateError.invalidDate) {
            try UnfinishedWorkReader.load(in: store, interval: DateInterval(start: unsupported, duration: 86_400))
        }
    }
}
