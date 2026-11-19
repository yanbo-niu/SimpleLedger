import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct TransactionAccountTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func banks(in store: ModelContainer) throws -> [UUID] {
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let accounts = [SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 10000),
                        SGDAccount(name: "银行卡2", type: .bank, initialBalanceCents: 20000)]  // 3.0: no negative balances
        accounts.forEach { writer.insert($0) }
        try writer.save()
        return accounts.map(\.id)
    }

    private func draft() -> ManualTransactionDraft {
        var value = ManualTransactionDraft()
        value.amountText = "5.80"
        value.description = "午餐"
        return value
    }

    private func record(_ id: UUID, in store: ModelContainer) throws -> LedgerTransaction {
        let reader = ModelContext(store)
        let descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        return try #require(try reader.fetch(descriptor).first)
    }

    @Test func selectingAnyBankMapsExpenseAndIncomeWithoutChangingOpeningBalances() throws {
        let store = try container()
        let ids = try banks(in: store)
        var expense = draft()
        expense.accountSelection = .account(ids[1])
        let expenseID = try #require(try ManualTransactionSaver().save(expense, in: store))
        let savedExpense = try record(expenseID, in: store)
        #expect(savedExpense.sourceAccountID == ids[1])
        #expect(savedExpense.destinationAccountID == nil)
        #expect(savedExpense.amountCents == 580)

        var income = draft()
        income.type = .personalIncome
        income.category = .familyTransfer
        income.accountSelection = .account(ids[0])
        let incomeID = try #require(try ManualTransactionSaver().save(income, in: store))
        let savedIncome = try record(incomeID, in: store)
        #expect(savedIncome.sourceAccountID == nil)
        #expect(savedIncome.destinationAccountID == ids[0])
        let accounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.first { $0.id == ids[0] }?.initialBalanceCents == 10000)
        #expect(accounts.first { $0.id == ids[1] }?.initialBalanceCents == 20000)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @Test func unspecifiedStaysEmptyEvenWithOneBankAndUnknownSelectionCannotSave() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.insert(SGDAccount(name: "唯一银行卡", type: .bank))
        try writer.save()
        let id = try #require(try ManualTransactionSaver().save(draft(), in: store))
        let unspecified = try record(id, in: store)
        #expect(unspecified.sourceAccountID == nil)
        #expect(unspecified.destinationAccountID == nil)
        var invalid = draft()
        invalid.accountSelection = .account(UUID())
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(invalid, in: store) }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        var edit = ManualTransactionDraft(transaction: unspecified)
        edit.accountSelection = .account(UUID())
        edit.amountText = "99"
        #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
        #expect(try record(id, in: store).amountCents == 580)
    }

    @Test func ordinaryEditsPreserveBothUnknownLegacyReferencesEvenWhenTypeChanges() throws {
        let store = try container()
        let writer = ModelContext(store)
        let source = UUID(), destination = UUID()
        let transaction = LedgerTransaction(
            transactionDate: .now, type: .personalExpense, category: .meal,
            transactionDescription: "旧记录", amountCents: 580, sourceAccountID: source,
            destinationAccountID: destination, originalInput: "原始输入"
        )
        writer.insert(transaction)
        try writer.save()
        var edit = ManualTransactionDraft(transaction: transaction)
        #expect(edit.accountSelection == .keepExisting)
        edit.type = .personalIncome
        edit.moveKnownAccountWhenChangingType(from: .personalExpense, availableAccountIDs: [source, destination])
        #expect(edit.accountSelection == .keepExisting)
        edit.category = .familyTransfer
        edit.description = "只改内容与类型"
        #expect(try TransactionEditor().update(id: transaction.id, draft: edit, in: store))
        let saved = try record(transaction.id, in: store)
        #expect(saved.sourceAccountID == source)
        #expect(saved.destinationAccountID == destination)
        #expect(saved.originalInput == "原始输入")
        #expect(saved.id == transaction.id)
    }

    @Test func changingTypeMovesKnownSingleAccountButKeepsUnknownAndUnusualReferences() throws {
        let store = try container()
        let ids = try banks(in: store)
        var initial = draft()
        initial.accountSelection = .account(ids[0])
        let id = try #require(try ManualTransactionSaver().save(initial, in: store))
        var income = ManualTransactionDraft(transaction: try record(id, in: store))
        income.type = .personalIncome
        income.category = .familyTransfer
        income.moveKnownAccountWhenChangingType(from: .personalExpense, availableAccountIDs: Set(ids))
        #expect(income.accountSelection == .account(ids[0]))
        #expect(try TransactionEditor().update(id: id, draft: income, in: store))
        let savedIncome = try record(id, in: store)
        #expect(savedIncome.sourceAccountID == nil)
        #expect(savedIncome.destinationAccountID == ids[0])

        var expense = ManualTransactionDraft(transaction: savedIncome)
        expense.type = .personalExpense
        expense.category = .meal
        expense.moveKnownAccountWhenChangingType(from: .personalIncome, availableAccountIDs: Set(ids))
        #expect(try TransactionEditor().update(id: id, draft: expense, in: store))
        let savedExpense = try record(id, in: store)
        #expect(savedExpense.sourceAccountID == ids[0])
        #expect(savedExpense.destinationAccountID == nil)
        #expect(savedExpense.amountCents == 580)

        // A missing account and a reference on an unusual side are not guessed.
        for source in [UUID(), ids[0]] {
            let legacy = LedgerTransaction(
                transactionDate: .now, type: .personalIncome, category: .familyTransfer,
                transactionDescription: "旧记录", amountCents: 580,
                sourceAccountID: source, originalInput: "原文"
            )
            var legacyDraft = ManualTransactionDraft(transaction: legacy)
            legacyDraft.type = .personalExpense
            legacyDraft.moveKnownAccountWhenChangingType(from: .personalIncome, availableAccountIDs: Set(ids))
            #expect(legacyDraft.accountSelection == .keepExisting)
            legacyDraft.type = .personalIncome
            legacyDraft.moveKnownAccountWhenChangingType(from: .personalExpense, availableAccountIDs: [])
            #expect(legacyDraft.accountSelection == .keepExisting)
        }
    }

    @Test func cancelledAndFailedAccountChangesDoNotReplaceSavedReferences() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let ids = try banks(in: store)
        var initial = draft()
        initial.accountSelection = .account(ids[0])
        let id = try #require(try ManualTransactionSaver().save(initial, in: store))
        let saved = try record(id, in: store)
        var edit = ManualTransactionDraft(transaction: saved)
        edit.accountSelection = .account(ids[1])
        #expect(try record(id, in: store).sourceAccountID == ids[0])
        var shouldFail = true
        let editor = TransactionEditor { context in
            if shouldFail { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try editor.update(id: id, draft: edit, in: store) }
        #expect(try record(id, in: store).sourceAccountID == ids[0])
        shouldFail = false
        #expect(try editor.update(id: id, draft: edit, in: store))
        #expect(try record(id, in: store).sourceAccountID == ids[1])
    }

    @Test func reassignmentRenameAndExplicitClearSurviveDiskReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("accounts.store")
        var transactionID: UUID?
        var bankIDs: [UUID] = []
        try autoreleasepool {
            let store = try container(at: url)
            bankIDs = try banks(in: store)
            var initial = draft()
            initial.accountSelection = .account(bankIDs[0])
            let id = try #require(try ManualTransactionSaver().save(initial, in: store))
            transactionID = id
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.accountSelection = .account(bankIDs[1])
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            let writer = ModelContext(store)
            let renamed = try #require(try writer.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == bankIDs[1] })
            renamed.name = "改名后的银行卡"
            try writer.save()
        }
        let id = try #require(transactionID)
        try autoreleasepool {
            let store = try container(at: url)
            let saved = try record(id, in: store)
            #expect(saved.sourceAccountID == bankIDs[1])
            #expect(saved.amountCents == 580)
            let accounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
            #expect(accounts.first { $0.id == bankIDs[1] }?.name == "改名后的银行卡")
            var edit = ManualTransactionDraft(transaction: saved)
            edit.accountSelection = .unspecified
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        }
        try autoreleasepool {
            let store = try container(at: url)
            let saved = try record(id, in: store)
            #expect(saved.sourceAccountID == nil)
            #expect(saved.destinationAccountID == nil)
            #expect(saved.amountCents == 580)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 2)
        }
    }
}
