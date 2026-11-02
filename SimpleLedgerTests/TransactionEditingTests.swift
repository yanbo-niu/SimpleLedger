import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct TransactionEditingTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func records(in store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
    }

    private func create(in store: ModelContainer) throws -> LedgerTransaction {
        var draft = ManualTransactionDraft()
        draft.amountText = "5.80"
        draft.description = "午餐"
        _ = try ManualTransactionSaver().save(draft, in: store)
        return try #require(try records(in: store).first)
    }

    @Test func editingUpdatesOnlyEditableFieldsWithoutDuplicating() throws {
        let store = try container()
        let context = ModelContext(store)
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let transaction = LedgerTransaction(
            transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "午餐", merchantOrLocation: "旧商户", amountCents: 580,
            sourceAccountID: UUID(), destinationAccountID: UUID(), notes: "旧备注",
            originalInput: "  原始输入保持不变\n", aiProcessingStatus: .succeeded,
            reviewStatus: .needsReview, settlementStatus: .unsettled, createdAt: created
        )
        context.insert(transaction)
        try context.save()
        let id = transaction.id
        let source = transaction.sourceAccountID
        let destination = transaction.destinationAccountID
        var draft = ManualTransactionDraft(transaction: transaction)
        #expect(draft.amountText == "5.80")
        draft.amountText = "8.50"
        draft.category = .transport
        draft.date = Date(timeIntervalSince1970: 1_800_000_001)
        draft.description = "  地铁  "
        draft.merchantOrLocation = "  车站  "
        draft.notes = "  新备注  "
        let editor = TransactionEditor()
        #expect(try editor.update(id: id, draft: draft, in: store))
        #expect(!(try editor.update(id: id, draft: draft, in: store)))
        let saved = try records(in: store)
        #expect(saved.count == 1)
        let edited = try #require(saved.first)
        #expect(edited.id == id)
        #expect(edited.amountCents == 850)
        #expect(edited.category == .transport)
        #expect(edited.transactionDescription == "地铁")
        #expect(edited.merchantOrLocation == "车站")
        #expect(edited.notes == "新备注")
        #expect(edited.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: draft.date))
        #expect(edited.originalInput == "  原始输入保持不变\n")
        #expect(edited.createdAt == created)
        #expect(edited.modifiedAt > created)
        #expect(edited.sourceAccountID == source)
        #expect(edited.destinationAccountID == destination)
        #expect(edited.aiProcessingStatus == .succeeded)
        #expect(edited.reviewStatus == .needsReview)
        #expect(edited.settlementStatus == .unsettled)
        #expect(editor.isCompleted)
        #expect(!editor.isSaving)
    }

    @Test func switchingToIncomeRequiresMatchingCategoryAndKeepsID() throws {
        let store = try container()
        let transaction = try create(in: store)
        var draft = ManualTransactionDraft(transaction: transaction)
        draft.type = .personalIncome
        #expect(draft.categories == TransactionCategory.incomeCategories)
        #expect(throws: (any Error).self) {
            try TransactionEditor().update(id: transaction.id, draft: draft, in: store)
        }
        draft.category = .partTimeIncome
        draft.amountText = "100"
        #expect(try TransactionEditor().update(id: transaction.id, draft: draft, in: store))
        let saved = try #require(try records(in: store).first)
        #expect(saved.id == transaction.id)
        #expect(saved.type == .personalIncome)
        #expect(saved.category == .partTimeIncome)
        #expect(saved.amountCents == 10000)
        #expect(saved.sourceAccountID == nil)
        #expect(saved.destinationAccountID == nil)
    }

    @Test func invalidEditsLeaveStoredTransactionUnchanged() throws {
        let store = try container()
        let transaction = try create(in: store)
        let modified = transaction.modifiedAt
        for input in ["", "0", "-1", "8.501", "abc", "92233720368547758.08"] {
            var draft = ManualTransactionDraft(transaction: transaction)
            draft.amountText = input
            draft.description = "不得保存"
            #expect(throws: (any Error).self) {
                try TransactionEditor().update(id: transaction.id, draft: draft, in: store)
            }
        }
        var blank = ManualTransactionDraft(transaction: transaction)
        blank.description = " \n"
        #expect(throws: (any Error).self) {
            try TransactionEditor().update(id: transaction.id, draft: blank, in: store)
        }
        let saved = try #require(try records(in: store).first)
        #expect(saved.amountCents == 580)
        #expect(saved.transactionDescription == "午餐")
        #expect(saved.modifiedAt == modified)
        #expect(try records(in: store).count == 1)
    }

    @Test func unsupportedAndMissingRecordsAreNeverRecreatedOrConverted() throws {
        let store = try container()
        let context = ModelContext(store)
        var draft = ManualTransactionDraft()
        draft.amountText = "8.50"
        draft.description = "修改"
        for type in [TransactionType.nonPersonalPayment, .internalTransfer, .balanceAdjustment] {
            let record = LedgerTransaction(
                transactionDate: .now, type: type, transactionDescription: "保留",
                amountCents: 580, originalInput: "原文"
            )
            context.insert(record)
            try context.save()
            #expect(throws: (any Error).self) {
                try TransactionEditor().update(id: record.id, draft: draft, in: store)
            }
            let saved = try #require(try records(in: store).first { $0.id == record.id })
            #expect(saved.type == type)
            #expect(saved.amountCents == 580)
        }
        #expect(throws: (any Error).self) {
            try TransactionEditor().update(id: UUID(), draft: draft, in: store)
        }
        #expect(throws: (any Error).self) { try TransactionEditor().delete(id: UUID(), in: store) }
        #expect(try records(in: store).count == 3)
    }

    @Test func failedUpdateRollsBackAndAllowsRetry() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let transaction = try create(in: store)
        var draft = ManualTransactionDraft(transaction: transaction)
        draft.amountText = "8.50"
        draft.notes = "重试后保留"
        var attempts = 0
        let editor = TransactionEditor { context in
            attempts += 1
            if attempts == 1 { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try editor.update(id: transaction.id, draft: draft, in: store) }
        #expect(!editor.isCompleted)
        #expect(!editor.isSaving)
        let unchanged = try #require(try records(in: store).first)
        #expect(unchanged.amountCents == 580)
        #expect(unchanged.notes == nil)
        #expect(try editor.update(id: transaction.id, draft: draft, in: store))
        #expect(!(try editor.update(id: transaction.id, draft: draft, in: store)))
        #expect(attempts == 2)
        let saved = try #require(try records(in: store).first)
        #expect(saved.amountCents == 850)
        #expect(saved.notes == "重试后保留")
        #expect(try records(in: store).count == 1)
    }

    @Test func failedDeletionRollsBackAndRetryDeletesOnlyTarget() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let transaction = try create(in: store)
        var other = ManualTransactionDraft()
        other.amountText = "12.50"
        other.description = "不得删除"
        let otherID = try #require(try ManualTransactionSaver().save(other, in: store))
        var attempts = 0
        let editor = TransactionEditor { context in
            attempts += 1
            if attempts == 1 { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try editor.delete(id: transaction.id, in: store) }
        #expect(try records(in: store).count == 2)
        #expect(!editor.isCompleted)
        #expect(!editor.isSaving)
        #expect(try editor.delete(id: transaction.id, in: store))
        #expect(!(try editor.delete(id: transaction.id, in: store)))
        #expect(attempts == 2)
        let remaining = try records(in: store)
        #expect(remaining.count == 1)
        #expect(remaining.first?.id == otherID)
        #expect(remaining.first?.amountCents == 1250)
    }

    @Test func editedAndDeletedRecordsStayCorrectAfterDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("editing.store")
        var id: UUID?
        do {
            let store = try container(at: url)
            let transaction = try create(in: store)
            id = transaction.id
            var draft = ManualTransactionDraft(transaction: transaction)
            draft.amountText = "8.50"
            draft.type = .personalIncome
            draft.category = .scholarshipOrGrant
            #expect(try TransactionEditor().update(id: transaction.id, draft: draft, in: store))
        }
        let savedID = try #require(id)
        do {
            let store = try container(at: url)
            let saved = try #require(try records(in: store).first)
            #expect(saved.id == savedID)
            #expect(saved.amountCents == 850)
            #expect(saved.type == .personalIncome)
            #expect(saved.category == .scholarshipOrGrant)
            #expect(try records(in: store).count == 1)
            #expect(try TransactionEditor().delete(id: savedID, in: store))
        }
        let reopened = try container(at: url)
        #expect(try records(in: reopened).isEmpty)
    }
}
