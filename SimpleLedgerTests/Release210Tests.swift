import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 2.10 clean-up: one shared amount parser, the new on-screen amount format
/// "SGD 1,226.00", and a 10-second undo window used by both the toast and the
/// store.
@MainActor
struct Release210Tests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    // MARK: Amount parsing (three entry points, one parser)

    @Test func signedParserKeepsItsRulesAndMessages() throws {
        #expect(try SGDAmount.parseSigned(" -5.8 ") == -580)
        #expect(try SGDAmount.parseSigned("+12") == 1200)
        #expect(try SGDAmount.parseSigned("0") == 0)
        #expect(try SGDAmount.parseSigned("-92233720368547758.08") == Int64.min)
        for bad in ["", "-", "1.234", "1,00", "S$1", "1e2", ".5"] {
            #expect(throws: ManualTransactionError.invalidMovementAmount) { try SGDAmount.parseSigned(bad) }
        }
        #expect(throws: ManualTransactionError.amountOutOfRange) { try SGDAmount.parseSigned("92233720368547758.08") }
    }

    @Test func positiveParserRejectsSignsAndZero() throws {
        #expect(try SGDAmount.parse("5.8") == 580)
        #expect(try SGDAmount.parse("92233720368547758.07") == Int64.max)
        for bad in ["0", "0.00", "-5", "+5", "", "abc"] {
            #expect(throws: ManualTransactionError.invalidAmount) { try SGDAmount.parse(bad) }
        }
        #expect(throws: ManualTransactionError.amountOutOfRange) { try SGDAmount.parse("92233720368547758.08") }
    }

    @Test func openingBalanceUsesTheSameParserWithAccountMessages() throws {
        var draft = AccountDraft()
        draft.initialBalanceText = "-12.5"
        #expect(try draft.validatedBalance() == -1250)
        draft.initialBalanceText = "-92233720368547758.08"
        #expect(try draft.validatedBalance() == Int64.min)
        draft.initialBalanceText = "1.234"
        #expect(throws: AccountError.self) { try draft.validatedBalance() }
        draft.initialBalanceText = "92233720368547758.08"
        do { _ = try draft.validatedBalance(); Issue.record("expected out of range") }
        catch let error as AccountError { #expect(error.errorDescription == AccountError.balanceOutOfRange.errorDescription) }
    }

    // MARK: On-screen amount text

    @Test func amountsShowCurrencyCodeFirstWithGrouping() {
        #expect(SGDAmount.display(122_600) == "SGD 1,226.00")
        #expect(SGDAmount.display(-580) == "-SGD 5.80")
        #expect(SGDAmount.display(0) == "SGD 0.00")
        #expect(SGDAmount.displaySigned(50_000) == "+SGD 500.00")
        #expect(SGDAmount.displaySigned(-580) == "-SGD 5.80")
        #expect(SGDAmount.displaySigned(0) == "SGD 0.00")
        #expect(SGDAmount.display(Int64.min) == "-SGD 92,233,720,368,547,758.08")
        #expect(AmountStyle.magnitude(-41_260) == "SGD 412.60")
    }

    // MARK: Undo window

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func store() -> CandidateReviewStore {
        CandidateReviewStore(
            paymentMemory: PaymentPreferenceStore(settings: PaymentHabitSettings(
                defaults: UserDefaults(suiteName: "release210-\(UUID())")!)),
            summaries: CandidateSummaryStore(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("release210-\(UUID()).json")))
    }

    /// One pending lunch candidate; returns the group ID.
    private func seedApprovedLunch(in container: ModelContainer, review: CandidateReviewStore) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "午饭", createdAt: created, status: .needsReview)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
            type: .personalExpense, category: .meal, transactionDescription: "午饭",
            actualAmountCents: -580, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: "午饭", ambiguities: [])
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source),
                                          candidates: [candidate], ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: source.id, position: 0))
        try context.save()
        let request = try review.prepareApproval(groupID: parsed.id, expectedRevision: 0, in: container)
        _ = try review.approve(request, in: container)
        return parsed.id
    }

    private func receipt(_ groupID: UUID, in container: ModelContainer) throws -> (UUID, Date) {
        var descriptor = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.id == groupID })
        descriptor.includePendingChanges = false
        let group = try #require(try ModelContext(container).fetch(descriptor).first)
        return (try #require(group.approvalID), try #require(group.approvedAt))
    }

    @Test func undoWindowIsTenSecondsForToastAndStore() throws {
        #expect(CandidateReviewStore.undoWindow == 10)
        let container = try container()
        let review = store()
        let groupID = try seedApprovedLunch(in: container, review: review)
        let (approvalID, approvedAt) = try receipt(groupID, in: container)

        #expect(throws: CandidateReviewError.undoUnavailable) {
            try review.undoApproval(groupID: groupID, approvalID: approvalID,
                                    now: approvedAt.addingTimeInterval(11), in: container)
        }
        #expect(try FinancialLedgerReader.load(in: container).expenseCents == 580)

        try review.undoApproval(groupID: groupID, approvalID: approvalID,
                                now: approvedAt.addingTimeInterval(9), in: container)
        #expect(try FinancialLedgerReader.load(in: container).expenseCents == 0)
    }
}
