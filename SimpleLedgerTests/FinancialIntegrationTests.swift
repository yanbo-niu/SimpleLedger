import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialIntegrationTests {
    @Test func unitTestHostIsIsolated() {
        #expect(Stage15TestIsolation.isUnitTestHost)
        #expect(Stage15TestIsolation.detectedAtContainerCreation)
    }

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
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let accounts = [SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 10_000),
                        SGDAccount(name: "银行卡2", type: .bank, initialBalanceCents: 2_000)]
        accounts.forEach { context.insert($0) }
        try context.save()
        return accounts.map(\.id)
    }

    private func draft(_ amount: String = "5.80", selection: ManualAccountSelection = .unspecified) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.amountText = amount
        draft.description = "午餐"
        draft.accountSelection = selection
        return draft
    }

    private func transaction(_ id: UUID, in store: ModelContainer) throws -> LedgerTransaction {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.includePendingChanges = false
        return try #require(try context.fetch(descriptor).first)
    }

    private func calculation(_ store: ModelContainer) throws -> FinancialCalculation {
        try FinancialLedgerReader.load(in: store)
    }

    @Test func manualExpenseIncomeAndUnspecifiedAccountPersistApprovedFinancials() throws {
        let store = try container()
        let ids = try banks(in: store)
        let expenseID = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        var income = draft("12.50", selection: .account(ids[0]))
        income.type = .personalIncome
        income.category = .partTimeIncome
        _ = try ManualTransactionSaver().save(income, in: store)
        let unspecifiedID = try #require(try ManualTransactionSaver().save(draft("2"), in: store))
        let expense = try transaction(expenseID, in: store)
        #expect(expense.financialVersion == 1)
        #expect(expense.financialState == .approved)
        #expect(try expense.readFinancials() == TransactionFinancials(
            actualAmountCents: -580, movements: [.init(accountID: ids[0], deltaCents: -580)], paymentMethod: .sgdAccount
        ))
        #expect(try transaction(unspecifiedID, in: store).readFinancials() == TransactionFinancials(actualAmountCents: -200, movements: []))
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_670, ids[1]: 2_000])
        #expect(result.expenseCents == 780)
        #expect(result.incomeCents == 1_250)
        #expect(result.netCents == 470)
        #expect(result.excludedTransactionIDs.isEmpty)
        let accounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.first { $0.id == ids[0] }?.initialBalanceCents == 10_000)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @Test func editingAmountReassignmentAndClearReplaceTheOriginalInfluence() throws {
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        let original = try transaction(id, in: store)
        let input = original.originalInput
        let created = original.createdAt
        var edit = ManualTransactionDraft(transaction: original)
        edit.amountText = "8.50"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try calculation(store).balances == [ids[0]: 9_150, ids[1]: 2_000])
        edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.accountSelection = .account(ids[1])
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 1_150])
        edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.accountSelection = .unspecified
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        let cleared = try calculation(store)
        #expect(cleared.balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(cleared.expenseCents == 850)
        let final = try transaction(id, in: store)
        #expect(final.originalInput == input)
        #expect(final.createdAt == created)
        #expect(final.id == id)
        #expect(try final.readFinancials().movements.isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func RMBAndAccountSwitchesKeepActualAmountAndRemovePreviousMovements() throws {
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.accountSelection = .rmb
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        let rmb = try transaction(id, in: store)
        #expect(try rmb.readFinancials() == TransactionFinancials(actualAmountCents: -580, movements: [], paymentMethod: .rmb))
        #expect(try calculation(store).balances[ids[0]] == 10_000)
        edit = ManualTransactionDraft(transaction: rmb)
        #expect(edit.accountSelection == .rmb)
        edit.accountSelection = .account(ids[1])
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 1_420])
        #expect(result.expenseCents == 580)
        #expect(result.netCents == -580)

        var invalidIncome = draft(selection: .rmb)
        invalidIncome.type = .personalIncome
        invalidIncome.category = .familyTransfer
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(invalidIncome, in: store) }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try calculation(store) == result)
    }

    @Test func changingIncomeExpenseDirectionUpdatesTheSameKnownAccountOnce() throws {
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.type = .personalIncome
        edit.category = .familyTransfer
        edit.moveKnownAccountWhenChangingType(from: .personalExpense, availableAccountIDs: Set(ids))
        let editor = TransactionEditor()
        #expect(try editor.update(id: id, draft: edit, in: store))
        #expect(!(try editor.update(id: id, draft: edit, in: store)))
        let result = try calculation(store)
        #expect(result.balances[ids[0]] == 10_580)
        #expect(result.expenseCents == 0)
        #expect(result.incomeCents == 580)
        #expect(try transaction(id, in: store).readFinancials().movements == [.init(accountID: ids[0], deltaCents: 580)])
    }

    @Test func optionalPaymentMethodWithAnAccountIsPreservedUntilExplicitlySelected() throws {
        let store = try container()
        let ids = try banks(in: store)
        let writer = ModelContext(store)
        let record = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
            transactionDescription: "渠道未注明", amountCents: 580, originalInput: "保留来源")
        try record.setFinancials(TransactionFinancials(actualAmountCents: -580,
            movements: [.init(accountID: ids[0], deltaCents: -580)]), state: .approved)
        writer.insert(record)
        try writer.save()
        let id = record.id
        var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        #expect(edit.originalSourceAccountID == nil)
        #expect(edit.originalDestinationAccountID == nil)
        #expect(edit.accountSelection == .keepExisting)
        #expect(!edit.preservesIndependentMovements)
        #expect(LedgerPresentation.paymentText(for: record) == "支付方式未指定")
        edit.notes = "仅修改备注"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try transaction(id, in: store).readFinancials().paymentMethod == nil)
        #expect(try calculation(store).balances[ids[0]] == 9_420)

        edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.amountText = "8.50"
        #expect(try edit.financialPreview(accountIDs: Set(ids)) == TransactionFinancials(
            actualAmountCents: -850, movements: [.init(accountID: ids[0], deltaCents: -850)]))
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try transaction(id, in: store).readFinancials().paymentMethod == nil)
        #expect(try calculation(store).balances[ids[0]] == 9_150)

        edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.type = .personalIncome
        edit.category = .familyTransfer
        edit.moveKnownAccountWhenChangingType(from: .personalExpense, availableAccountIDs: Set(ids))
        #expect(edit.accountSelection == .keepExisting)
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try transaction(id, in: store).readFinancials() == TransactionFinancials(
            actualAmountCents: 850, movements: [.init(accountID: ids[0], deltaCents: 850)]))
        #expect(try calculation(store).balances[ids[0]] == 10_850)

        edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.accountSelection = .account(ids[0])
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try transaction(id, in: store).readFinancials().paymentMethod == .sgdAccount)
        #expect(try calculation(store).balances[ids[0]] == 10_850)
    }

    @Test func failedNewSaveAndRetryNeverLeaveOrDuplicateFinancialImpact() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let ids = try banks(in: store)
        var attempts = 0
        let saver = ManualTransactionSaver { context in
            attempts += 1
            if attempts == 1 { throw Failure.simulated }
            try context.save()
        }
        let value = draft(selection: .account(ids[0]))
        #expect(throws: (any Error).self) { try saver.save(value, in: store) }
        #expect(try calculation(store).balances[ids[0]] == 10_000)
        #expect(try calculation(store).expenseCents == 0)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        let id = try #require(try saver.save(value, in: store))
        #expect(try saver.save(value, in: store) == nil)
        #expect(try calculation(store).balances[ids[0]] == 9_420)
        #expect(try transaction(id, in: store).financialState == .approved)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func failedReassignmentAndDeletionKeepOriginalBalancesUntilSuccessfulRetry() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.amountText = "8.50"
        edit.accountSelection = .account(ids[1])
        var failUpdate = true
        let editor = TransactionEditor { context in
            if failUpdate { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try editor.update(id: id, draft: edit, in: store) }
        #expect(try calculation(store).balances == [ids[0]: 9_420, ids[1]: 2_000])
        #expect(try transaction(id, in: store).readFinancials().actualAmountCents == -580)
        failUpdate = false
        #expect(try editor.update(id: id, draft: edit, in: store))
        let updated = try calculation(store)
        #expect(updated.balances == [ids[0]: 10_000, ids[1]: 1_150])
        var failDeletion = true
        let deleter = TransactionEditor { context in
            if failDeletion { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try deleter.delete(id: id, in: store) }
        #expect(try calculation(store) == updated)
        failDeletion = false
        #expect(try deleter.delete(id: id, in: store))
        #expect(!(try deleter.delete(id: id, in: store)))
        #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(try calculation(store).expenseCents == 0)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func repeatedCommittedReadsIgnoreOtherContextDraftsAndPreserveStoredMetadata() throws {
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        let saved = try transaction(id, in: store)
        let modified = saved.modifiedAt
        let financials = try saved.readFinancials()
        let dirtyContext = ModelContext(store)
        dirtyContext.autosaveEnabled = false
        let dirtyAccount = try #require(try dirtyContext.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == ids[0] })
        dirtyAccount.initialBalanceCents = 999_999
        dirtyContext.insert(try draft("99", selection: .account(ids[0])).makeTransaction(id: UUID()))
        let raw = RawEntry(originalText: "昨天午饭 99 元尚未转录", createdAt: .now)
        dirtyContext.insert(raw)
        for _ in 0..<20 {
            let result = try calculation(store)
            #expect(result.balances[ids[0]] == 9_420)
            #expect(result.expenseCents == 580)
            #expect(result.excludedTransactionIDs.isEmpty)
        }
        #expect(try transaction(id, in: store).modifiedAt == modified)
        #expect(try transaction(id, in: store).readFinancials() == financials)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        dirtyContext.rollback()

        let rawWriter = ModelContext(store)
        rawWriter.insert(RawEntry(originalText: "仅保存原文，不能影响余额", createdAt: .now))
        try rawWriter.save()
        #expect(try calculation(store).balances[ids[0]] == 9_420)
        #expect(try calculation(store).expenseCents == 580)
    }

    @Test func reviewAndPendingStatesRemainExcludedAfterMetadataEdits() throws {
        let store = try container()
        let ids = try banks(in: store)
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let states: [(AIProcessingStatus, ReviewStatus, FinancialState)] = [
            (.notRequested, .notRequired, .needsReview),
            (.notRequested, .needsReview, .needsReview),
            (.notRequested, .rejected, .approved),
            (.pending, .approved, .approved),
            (.processing, .approved, .approved),
            (.failed, .approved, .approved)
        ]
        var recordIDs: [UUID] = []
        for (ai, review, financialState) in states {
            let record = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
                transactionDescription: "不应计入", amountCents: 580, sourceAccountID: ids[0],
                originalInput: "保留状态", aiProcessingStatus: ai, reviewStatus: review)
            try record.setFinancials(TransactionFinancials(actualAmountCents: -580,
                movements: [.init(accountID: ids[0], deltaCents: -580)], paymentMethod: .sgdAccount), state: financialState)
            context.insert(record)
            recordIDs.append(record.id)
        }
        try context.save()
        for (index, id) in recordIDs.enumerated() {
            var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
            edit.notes = "仅修改备注"
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            let saved = try transaction(id, in: store)
            #expect(saved.aiProcessingStatus == states[index].0)
            #expect(saved.reviewStatus == states[index].1)
        }
        let result = try calculation(store)
        #expect(result.excludedTransactionIDs == Set(recordIDs))
        #expect(result.balances[ids[0]] == 10_000)
        #expect(result.expenseCents == 0)
    }

    @Test func specialFinancialValuesSurviveMetadataEditsWithoutDefaultingToEqualAmounts() throws {
        let store = try container()
        let ids = try banks(in: store)
        let context = ModelContext(store)
        let record = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
            transactionDescription: "自己承担一部分", amountCents: 2_000, sourceAccountID: ids[0], originalInput: "原文")
        let values = TransactionFinancials(actualAmountCents: -1_000,
            movements: [.init(accountID: ids[0], deltaCents: -2_000)], paymentMethod: .sgdAccount)
        try record.setFinancials(values, state: .approved)
        context.insert(record)
        try context.save()
        var edit = ManualTransactionDraft(transaction: record)
        edit.notes = "明确保留两个金额"
        #expect(try TransactionEditor().update(id: record.id, draft: edit, in: store))
        #expect(try transaction(record.id, in: store).readFinancials() == values)
        let result = try calculation(store)
        #expect(result.expenseCents == 1_000)
        #expect(result.balances[ids[0]] == 8_000)
        edit.amountText = "15"
        #expect(try TransactionEditor().update(id: record.id, draft: edit, in: store))
        let updated = try transaction(record.id, in: store)
        #expect(try updated.readFinancials() == TransactionFinancials(actualAmountCents: -1_500,
            movements: [.init(accountID: ids[0], deltaCents: -2_000)], paymentMethod: .sgdAccount))
        #expect(try calculation(store).expenseCents == 1_500)
        #expect(try calculation(store).balances[ids[0]] == 8_000)
    }

    @Test func missingSelectedAccountCannotChangeSavedFinancialValues() throws {
        let store = try container()
        let ids = try banks(in: store)
        let id = try #require(try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store))
        let baseline = try calculation(store)
        var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
        edit.accountSelection = .account(UUID())
        edit.amountText = "99"
        #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(draft(selection: .account(UUID())), in: store) }
        #expect(try calculation(store) == baseline)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func editReassignmentRenameAndDeletionRecalculateAfterDatabaseReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("financial-lifecycle.store")
        var ids: [UUID] = []
        var transactionID: UUID?
        var rawID: UUID?
        try autoreleasepool {
            let store = try container(at: url)
            ids = try banks(in: store)
            transactionID = try ManualTransactionSaver().save(draft(selection: .account(ids[0])), in: store)
            let writer = ModelContext(store)
            let raw = RawEntry(originalText: "保留来源", createdAt: .now)
            writer.insert(raw)
            try writer.save()
            rawID = raw.id
            _ = try RawEntryRelationships().link(rawEntryID: raw.id, transactionIDs: [try #require(transactionID)], in: store)
        }
        let id = try #require(transactionID)
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try calculation(store).balances[ids[0]] == 9_420)
            var edit = ManualTransactionDraft(transaction: try transaction(id, in: store))
            edit.amountText = "8.50"
            edit.accountSelection = .account(ids[1])
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            let writer = ModelContext(store)
            let bank = try #require(try writer.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == ids[1] })
            bank.name = "同一账户的新名称"
            try writer.save()
            #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 1_150])
        }
        try autoreleasepool {
            let store = try container(at: url)
            let record = try transaction(id, in: store)
            #expect(record.sourceRawEntryID == rawID)
            #expect(record.sourceRawEntryText == "保留来源")
            #expect(try record.readFinancials().actualAmountCents == -850)
            #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 1_150])
            #expect(try TransactionEditor().delete(id: id, in: store))
        }
        try autoreleasepool {
            let store = try container(at: url)
            let result = try calculation(store)
            #expect(result.balances == [ids[0]: 10_000, ids[1]: 2_000])
            #expect(result.expenseCents == 0)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            let raw = try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first)
            #expect(raw.id == rawID)
            #expect(raw.linkedTransactionIDs == [id])
            #expect(raw.originalText == "保留来源")
        }
    }

    @Test func twoMovementsAndLargeExactIntegerAmountsSurviveDiskReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("two-financial-layers.store")
        var ids: [UUID] = []
        var recordID: UUID?
        let large: Int64 = 9_007_199_254_740_993
        try autoreleasepool {
            let store = try container(at: url)
            ids = try banks(in: store)
            let context = ModelContext(store)
            let record = LedgerTransaction(transactionDate: .now, type: .internalTransfer,
                transactionDescription: "双账户金额保存", amountCents: large, originalInput: "保留原文")
            try record.setFinancials(TransactionFinancials(actualAmountCents: 0, movements: [
                .init(accountID: ids[0], deltaCents: -large), .init(accountID: ids[1], deltaCents: large)
            ]), state: .approved)
            context.insert(record)
            try context.save()
            recordID = record.id
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let store = try container(at: url)
                let saved = try transaction(try #require(recordID), in: store)
                let values = try saved.readFinancials()
                #expect(values.actualAmountCents == 0)
                #expect(values.paymentMethod == nil)
                #expect(values.movements == [.init(accountID: ids[0], deltaCents: -large), .init(accountID: ids[1], deltaCents: large)])
                let result = try calculation(store)
                #expect(result.balances == [ids[0]: 10_000 - large, ids[1]: 2_000 + large])
                #expect(result.expenseCents == 0)
                #expect(result.incomeCents == 0)
                #expect(result.netCents == 0)
                #expect(saved.originalInput == "保留原文")
            }
        }
    }
}
