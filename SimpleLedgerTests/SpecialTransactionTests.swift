import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Stage 16 exercises the real manual save/edit boundary, then reads committed
/// balances. Every store is private to a test; no simulator user data is opened.
@MainActor
struct SpecialTransactionTests {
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

    private func accounts(in store: ModelContainer, openingBalances: [Int64] = [10_000, 2_000]) throws -> [UUID] {
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        var ids: [UUID] = []
        for (index, balance) in openingBalances.enumerated() {
            let account = SGDAccount(name: "测试账户\(index + 1)", type: index == 0 ? .bank : .cash,
                                     initialBalanceCents: balance)
            writer.insert(account)
            ids.append(account.id)
        }
        try writer.save()
        return ids
    }

    private func movement(_ id: UUID?, _ amount: String) -> ManualMovementDraft {
        ManualMovementDraft(accountID: id, amountText: amount)
    }

    private func special(_ type: TransactionType, _ movements: [ManualMovementDraft]) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.description = "明确的资金往来"
        draft.type = type
        draft.prepareForTypeChange(from: .personalExpense,
                                   availableAccountIDs: Set(movements.compactMap(\.accountID)))
        draft.movementDrafts = movements
        return draft
    }

    private func expense(_ amount: String, selection: ManualAccountSelection) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.amountText = amount
        draft.description = "个人消费"
        draft.selectPayment(selection)
        return draft
    }

    private func record(_ id: UUID, in store: ModelContainer) throws -> LedgerTransaction {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.includePendingChanges = false
        return try #require(try context.fetch(descriptor).first)
    }

    private func calculation(_ store: ModelContainer) throws -> FinancialCalculation {
        try FinancialLedgerReader.load(in: store)
    }

    private func count(_ store: ModelContainer) throws -> Int {
        try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>())
    }

    @Test func RMBExpenseUsesSuppliedSGDWithoutCreatingAnyAccountMovement() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let id = try #require(try ManualTransactionSaver().save(expense("8", selection: .rmb), in: store))
        let saved = try record(id, in: store)
        #expect(try saved.readFinancials() == TransactionFinancials(
            actualAmountCents: -800, movements: [], paymentMethod: .rmb))
        #expect(saved.sourceAccountID == nil)
        #expect(saved.destinationAccountID == nil)
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(result.expenseCents == 800)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == -800)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 2)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(throws: (any Error).self) {
            try ManualTransactionSaver().save(expense("", selection: .rmb), in: store)
        }
        #expect(try count(store) == 1)
    }

    @Test func historicalRMBMetadataEditsPreservePaymentAndLegacyValues() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let original = LedgerTransaction(transactionDate: .now, type: .personalExpense,
            category: .meal, transactionDescription: "历史人民币消费", amountCents: 2_000,
            sourceAccountID: ids[0], originalInput: "历史原文快照不可改写")
        let financials = TransactionFinancials(actualAmountCents: -1_000,
            movements: [], paymentMethod: .rmb)
        try original.setFinancials(financials, state: .approved)
        writer.insert(original)
        try writer.save()
        let originalID = original.id
        let originalCreatedAt = original.createdAt

        var edit = try LedgerReader.loadDraft(id: originalID, in: store)
        #expect(edit.amountText == "10.00")
        #expect(edit.accountSelection == .keepExisting)
        #expect(edit.usesCustomMovements)
        #expect(edit.movementDrafts.isEmpty)
        edit.notes = "只补历史说明"
        #expect(try edit.financialPreview(accountIDs: Set(ids)) == financials)
        #expect(try TransactionEditor().update(id: originalID, draft: edit, in: store))

        let saved = try record(originalID, in: store)
        #expect(saved.id == originalID)
        #expect(saved.createdAt == originalCreatedAt)
        #expect(saved.amountCents == 2_000)
        #expect(saved.sourceAccountID == ids[0])
        #expect(saved.destinationAccountID == nil)
        #expect(saved.originalInput == "历史原文快照不可改写")
        #expect(saved.notes == "只补历史说明")
        #expect(try saved.readFinancials() == financials)
        #expect(saved.paymentMethod == .rmb)
        let result = try calculation(store)
        #expect(result.expenseCents == 1_000)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == -1_000)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(result.excludedTransactionIDs.isEmpty)
        #expect(try count(store) == 1)
    }

    @Test func payingForAnotherPersonAndReceivingSGDForRMBNeverInflatePersonalTotals() throws {
        let store = try container()
        let ids = try accounts(in: store)
        var payment = special(.nonPersonalPayment, [movement(ids[0], "-12.00")])
        payment.description = "代舍友付款"
        payment.notes = "对方以人民币偿付，仅作备注"
        let paymentID = try #require(try ManualTransactionSaver().save(payment, in: store))
        let paid = try record(paymentID, in: store)
        #expect(try paid.readFinancials() == TransactionFinancials(actualAmountCents: 0,
            movements: [.init(accountID: ids[0], deltaCents: -1_200)], paymentMethod: .sgdAccount))
        #expect(paid.category == nil)
        #expect(try calculation(store).balances[ids[0]] == 8_800)

        var receipt = special(.nonPersonalPayment, [movement(ids[0], "+100")])
        receipt.description = "收朋友 SGD，交付人民币"
        let receiptID = try #require(try ManualTransactionSaver().save(receipt, in: store))
        let received = try record(receiptID, in: store)
        #expect(try received.readFinancials() == TransactionFinancials(actualAmountCents: 0,
            movements: [.init(accountID: ids[0], deltaCents: 10_000)], paymentMethod: .sgdAccount))
        #expect(received.category == nil)
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 18_800, ids[1]: 2_000])
        #expect(result.expenseCents == 0)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == 0)
        #expect(result.excludedTransactionIDs.isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 2)
    }

    @Test func internalTransferConservesTrackedSGDAndHasNoPersonalCategory() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let draft = special(.internalTransfer, [movement(ids[0], "-50"), movement(ids[1], "50.00")])
        let preview = try #require(try draft.financialPreview(accountIDs: Set(ids)))
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        let saved = try record(id, in: store)
        #expect(try saved.readFinancials() == preview)
        #expect(preview.actualAmountCents == 0)
        #expect(preview.movements == [.init(accountID: ids[0], deltaCents: -5_000),
                                      .init(accountID: ids[1], deltaCents: 5_000)])
        #expect(try FinancialEngine.checkedSum(preview.movements.map(\.deltaCents)) == 0)
        #expect(saved.sourceAccountID == ids[0])
        #expect(saved.destinationAccountID == ids[1])
        #expect(saved.category == nil)
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 5_000, ids[1]: 7_000])
        #expect(try FinancialEngine.checkedSum(Array(result.balances.values)) == 12_000)
        #expect(result.incomeCents == 0)
        #expect(result.expenseCents == 0)
        #expect(result.netCents == 0)
    }

    @Test func explicitBalanceAdjustmentsChangeBalanceWithoutEditingOpeningBalance() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let id = try #require(try ManualTransactionSaver().save(
            special(.balanceAdjustment, [movement(ids[0], "-2.50")]), in: store))
        let saved = try record(id, in: store)
        #expect(saved.actualAmountCents == 0)
        #expect(saved.category == nil)
        #expect(saved.amountCents == -250)
        #expect(saved.destinationAccountID == ids[0])
        #expect(try calculation(store).balances[ids[0]] == 9_750)

        var edit = ManualTransactionDraft(transaction: saved)
        edit.movementDrafts[0].amountText = "+3.25"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_325, ids[1]: 2_000])
        #expect(result.incomeCents == 0)
        #expect(result.expenseCents == 0)
        #expect(result.netCents == 0)
        let storedAccounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(storedAccounts.first { $0.id == ids[0] }?.initialBalanceCents == 10_000)
        #expect(try TransactionEditor().delete(id: id, in: store))
        #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 2_000])
    }

    @Test func deliberateActualAndMovementEditsRemainIndependent() throws {
        let store = try container()
        let ids = try accounts(in: store)
        var draft = expense("10", selection: .account(ids[0]))
        draft.setCustomMovements(true)
        #expect(draft.usesCustomMovements)
        draft.movementDrafts = [movement(ids[0], "-20")]
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        #expect(try calculation(store).expenseCents == 1_000)
        #expect(try calculation(store).balances[ids[0]] == 8_000)

        var edit = ManualTransactionDraft(transaction: try record(id, in: store))
        #expect(edit.usesCustomMovements)
        edit.amountText = "15"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try record(id, in: store).readFinancials().movements == [.init(accountID: ids[0], deltaCents: -2_000)])
        #expect(try calculation(store).expenseCents == 1_500)
        #expect(try calculation(store).balances[ids[0]] == 8_000)

        edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.movementDrafts = [movement(ids[1], "-15")]
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 500])
        #expect(result.expenseCents == 1_500)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == -1_500)
        #expect(try count(store) == 1)
    }

    @Test func enablingCustomMovementsCopiesTheCurrentOrdinaryPreview() throws {
        let scenarios: [(PaymentMethod?, TransactionType)] = [
            (.sgdAccount, .personalExpense),
            (nil, .personalExpense),
            (nil, .personalIncome)
        ]
        for (channel, finalType) in scenarios {
            let store = try container()
            let ids = try accounts(in: store)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            let original = LedgerTransaction(transactionDate: .now, type: .personalExpense,
                category: .meal, transactionDescription: "原普通消费", amountCents: 580,
                sourceAccountID: ids[0], originalInput: "原始输入")
            try original.setFinancials(TransactionFinancials(actualAmountCents: -580,
                movements: [.init(accountID: ids[0], deltaCents: -580)], paymentMethod: channel),
                state: .approved)
            writer.insert(original)
            try writer.save()

            var edit = try LedgerReader.loadDraft(id: original.id, in: store)
            #expect(edit.accountSelection == .keepExisting)
            #expect(!edit.usesCustomMovements)
            edit.amountText = "8.50"
            edit.type = finalType
            edit.prepareForTypeChange(from: .personalExpense, availableAccountIDs: Set(ids))
            #expect(edit.accountSelection == .keepExisting)
            let current = try #require(try edit.financialPreview(accountIDs: Set(ids)))
            let signedAmount: Int64 = finalType == .personalExpense ? -850 : 850
            #expect(current.actualAmountCents == signedAmount)
            #expect(current.movements == [.init(accountID: ids[0], deltaCents: signedAmount)])
            #expect(current.paymentMethod == channel)

            edit.setCustomMovements(true)
            let custom = try #require(try edit.financialPreview(accountIDs: Set(ids)))
            #expect(custom.actualAmountCents == current.actualAmountCents)
            #expect(custom.movements == current.movements)
            #expect(try TransactionEditor().update(id: original.id, draft: edit, in: store))
            #expect(try record(original.id, in: store).readFinancials() == custom)
            let result = try calculation(store)
            #expect(result.balances == [ids[0]: 10_000 + signedAmount, ids[1]: 2_000])
            #expect(result.expenseCents == (finalType == .personalExpense ? 850 : 0))
            #expect(result.incomeCents == (finalType == .personalIncome ? 850 : 0))
            #expect(try count(store) == 1)
        }
    }

    @Test func callerCreatedKeepExistingDraftPreservesIndependentMovements() throws {
        let store = try container()
        let ids = try accounts(in: store)
        var original = expense("10", selection: .account(ids[0]))
        original.setCustomMovements(true)
        original.movementDrafts = [movement(ids[0], "-20")]
        let id = try #require(try ManualTransactionSaver().save(original, in: store))
        let inputSnapshot = try record(id, in: store).originalInput

        // Older callers can submit their own value draft without a reader snapshot.
        // Keeping the existing account never requests replacing its independent delta.
        var edit = expense("10", selection: .keepExisting)
        #expect(edit.originalFinancials == nil)
        #expect(!edit.usesCustomMovements)
        #expect(edit.movementDrafts.isEmpty)
        edit.notes = "只补备注"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try record(id, in: store).readFinancials() == TransactionFinancials(
            actualAmountCents: -1_000,
            movements: [.init(accountID: ids[0], deltaCents: -2_000)], paymentMethod: .sgdAccount))
        #expect(try record(id, in: store).notes == "只补备注")
        #expect(try calculation(store).expenseCents == 1_000)
        #expect(try calculation(store).balances == [ids[0]: 8_000, ids[1]: 2_000])

        edit.amountText = "15"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try record(id, in: store).readFinancials() == TransactionFinancials(
            actualAmountCents: -1_500,
            movements: [.init(accountID: ids[0], deltaCents: -2_000)], paymentMethod: .sgdAccount))
        #expect(try record(id, in: store).originalInput == inputSnapshot)
        #expect(try calculation(store).expenseCents == 1_500)
        #expect(try calculation(store).balances == [ids[0]: 8_000, ids[1]: 2_000])
        #expect(try count(store) == 1)
    }

    @Test func customPersonalMovementsAllowTwoAccountsWithoutAssumingTransferConservation() throws {
        let store = try container()
        let ids = try accounts(in: store)
        var draft = expense("10", selection: .account(ids[0]))
        draft.setCustomMovements(true)
        draft.movementDrafts = [movement(ids[0], "-12"), movement(ids[1], "2")]
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 8_800, ids[1]: 2_200])
        #expect(result.expenseCents == 1_000)
        #expect(try record(id, in: store).readFinancials().movements.count == 2)
        var edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.movementDrafts[1].amountText = "3"
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try calculation(store).balances == [ids[0]: 8_800, ids[1]: 2_300])
        #expect(try calculation(store).expenseCents == 1_000)
    }

    @Test func explicitPersonalAndNonPersonalChangesReplaceActualWithoutGuessingFromMovement() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let id = try #require(try ManualTransactionSaver().save(
            special(.nonPersonalPayment, [movement(ids[0], "-20")]), in: store))
        var edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.type = .personalExpense
        edit.prepareForTypeChange(from: .nonPersonalPayment, availableAccountIDs: Set(ids))
        #expect(edit.amountText.isEmpty)
        edit.amountText = "10"
        edit.category = .meal
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try calculation(store).expenseCents == 1_000)
        #expect(try calculation(store).balances[ids[0]] == 8_000)

        edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.type = .nonPersonalPayment
        edit.prepareForTypeChange(from: .personalExpense, availableAccountIDs: Set(ids))
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try record(id, in: store).actualAmountCents == 0)
        #expect(try record(id, in: store).category == nil)
        #expect(try calculation(store).expenseCents == 0)
        #expect(try calculation(store).incomeCents == 0)
        #expect(try calculation(store).balances[ids[0]] == 8_000)
        #expect(try count(store) == 1)
    }

    @Test func repeatedRMBAndSGDSwitchesRemoveCustomMovementsAndKeepActualAmount() throws {
        let store = try container()
        let ids = try accounts(in: store)
        var draft = expense("10", selection: .account(ids[0]))
        draft.setCustomMovements(true)
        draft.movementDrafts = [movement(ids[0], "-20")]
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))

        for _ in 0..<3 {
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.selectPayment(.rmb)
            #expect(!edit.usesCustomMovements)
            #expect(edit.movementDrafts.isEmpty)
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            #expect(try record(id, in: store).readFinancials() == TransactionFinancials(
                actualAmountCents: -1_000, movements: [], paymentMethod: .rmb))
            #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 2_000])

            edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.selectPayment(.account(ids[1]))
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            #expect(try record(id, in: store).readFinancials() == TransactionFinancials(actualAmountCents: -1_000,
                movements: [.init(accountID: ids[1], deltaCents: -1_000)], paymentMethod: .sgdAccount))
            #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 1_000])
            #expect(try calculation(store).expenseCents == 1_000)
        }
        #expect(try count(store) == 1)
    }

    @Test func repeatedTransferSavesEditsAndDeletionNeverDuplicateBalanceChanges() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let draft = special(.internalTransfer, [movement(ids[0], "-50"), movement(ids[1], "50")])
        let saver = ManualTransactionSaver()
        let id = try #require(try saver.save(draft, in: store))
        #expect(try saver.save(draft, in: store) == nil)
        let original = try record(id, in: store)
        let originalInput = original.originalInput
        let created = original.createdAt

        for _ in 0..<4 {
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.movementDrafts = [movement(ids[1], "-20"), movement(ids[0], "20")]
            let editor = TransactionEditor()
            #expect(try editor.update(id: id, draft: edit, in: store))
            #expect(!(try editor.update(id: id, draft: edit, in: store)))
            #expect(try calculation(store).balances == [ids[0]: 12_000, ids[1]: 0])
            #expect(try count(store) == 1)
        }
        let saved = try record(id, in: store)
        #expect(saved.id == id)
        #expect(saved.originalInput == originalInput)
        #expect(saved.createdAt == created)
        #expect(saved.sourceAccountID == ids[1])
        #expect(saved.destinationAccountID == ids[0])
        let deleter = TransactionEditor()
        #expect(try deleter.delete(id: id, in: store))
        #expect(!(try deleter.delete(id: id, in: store)))
        #expect(try calculation(store).balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(try count(store) == 0)
        #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: draft, in: store) }
        #expect(try count(store) == 0)
    }

    @Test func transfersRejectUnequalSameSignZeroDuplicateOrMissingAccountsBeforeSaving() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let baseline = try calculation(store)
        let invalid: [[ManualMovementDraft]] = [
            [], [movement(ids[0], "-10")],
            [movement(ids[0], "10"), movement(ids[1], "10")],
            [movement(ids[0], "-10"), movement(ids[1], "-10")],
            [movement(ids[0], "0"), movement(ids[1], "0")],
            [movement(ids[0], "-10"), movement(ids[0], "10")],
            [movement(nil, "-10"), movement(ids[1], "10")],
            [movement(ids[0], "-10"), movement(nil, "10")],
            [movement(ids[0], "-10"), movement(UUID(), "10")],
            [movement(UUID(), "-10"), movement(ids[1], "10")],
            [movement(ids[0], "-10"), movement(ids[1], "10"), movement(UUID(), "1")]
        ]
        for movements in invalid {
            #expect(throws: (any Error).self) {
                try ManualTransactionSaver().save(special(.internalTransfer, movements), in: store)
            }
            #expect(try calculation(store) == baseline)
            #expect(try count(store) == 0)
        }
        // 3.0: both ends are typed by hand; the gap is the fee.
        _ = try #require(try ManualTransactionSaver().save(
            special(.internalTransfer, [movement(ids[0], "-10"), movement(ids[1], "9.99")]), in: store))
        #expect(try calculation(store).balances == [ids[0]: 9_000, ids[1]: 2_999])
    }

    @Test func missingOrInvalidMovementReferencesCannotChangeExistingSpecialRecords() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let id = try #require(try ManualTransactionSaver().save(
            special(.internalTransfer, [movement(ids[0], "-10"), movement(ids[1], "10")]), in: store))
        let baseline = try calculation(store)
        let original = try record(id, in: store).readFinancials()
        for unavailableID in [nil, UUID()] as [UUID?] {
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.movementDrafts[1].accountID = unavailableID
            #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
            #expect(try calculation(store) == baseline)
            #expect(try record(id, in: store).readFinancials() == original)
        }
        for type in [TransactionType.nonPersonalPayment, .balanceAdjustment] {
            for movements in [[], [movement(nil, "1")], [movement(UUID(), "1")],
                              [movement(ids[0], "1"), movement(ids[1], "-1")]] {
                #expect(throws: (any Error).self) {
                    try ManualTransactionSaver().save(special(type, movements), in: store)
                }
            }
        }
        #expect(try count(store) == 1)
        #expect(try calculation(store) == baseline)
    }

    @Test func signedMovementParsingAndTransferConservationAreSafeAtIntegerLimits() throws {
        #expect(try Money.parseSigned(" -92233720368547758.08 ") == Int64.min)
        #expect(try Money.parseSigned("+92233720368547758.07") == Int64.max)
        #expect(try Money.parseSigned("0.00") == 0)
        #expect(try Money.parseSigned("-0.01") == -1)
        for text in ["", "--1", "+-1", "1.001", "1e3", "92233720368547758.08", "-92233720368547758.09"] {
            #expect(throws: (any Error).self) { try Money.parseSigned(text) }
        }
        let store = try container()
        // 3.0: the sending line starts at the maximum so it never goes negative.
        let ids = try accounts(in: store, openingBalances: [Int64.max, 0])
        let maximum = "92233720368547758.07"
        let id = try #require(try ManualTransactionSaver().save(
            special(.internalTransfer, [movement(ids[0], "-" + maximum), movement(ids[1], maximum)]), in: store))
        #expect(try calculation(store).balances == [ids[0]: 0, ids[1]: Int64.max])
        #expect(try calculation(store).netCents == 0)
        var edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.movementDrafts[0].amountText = "-92233720368547758.08"
        #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
        #expect(try calculation(store).balances == [ids[0]: 0, ids[1]: Int64.max])
    }

    @Test func failedSpecialSaveEditAndDeleteRollBackBothMovementsAndRetryOnce() throws {
        enum Failure: Error { case simulated }
        let store = try container()
        let ids = try accounts(in: store)
        let initial = try calculation(store)
        var fails = true
        let saver = ManualTransactionSaver { context in
            if fails { throw Failure.simulated }
            try context.save()
        }
        let draft = special(.internalTransfer, [movement(ids[0], "-50"), movement(ids[1], "50")])
        #expect(throws: (any Error).self) { try saver.save(draft, in: store) }
        #expect(try calculation(store) == initial)
        #expect(try count(store) == 0)
        fails = false
        let id = try #require(try saver.save(draft, in: store))
        #expect(try saver.save(draft, in: store) == nil)

        var edit = ManualTransactionDraft(transaction: try record(id, in: store))
        edit.movementDrafts = [movement(ids[0], "-25"), movement(ids[1], "25")]
        let beforeEdit = try calculation(store)
        fails = true
        let editor = TransactionEditor { context in
            if fails { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try editor.update(id: id, draft: edit, in: store) }
        #expect(try calculation(store) == beforeEdit)
        fails = false
        #expect(try editor.update(id: id, draft: edit, in: store))
        #expect(!(try editor.update(id: id, draft: edit, in: store)))
        let beforeDelete = try calculation(store)
        #expect(beforeDelete.balances == [ids[0]: 7_500, ids[1]: 4_500])
        fails = true
        let deleter = TransactionEditor { context in
            if fails { throw Failure.simulated }
            try context.save()
        }
        #expect(throws: (any Error).self) { try deleter.delete(id: id, in: store) }
        #expect(try calculation(store) == beforeDelete)
        fails = false
        #expect(try deleter.delete(id: id, in: store))
        #expect(!(try deleter.delete(id: id, in: store)))
        #expect(try calculation(store) == initial)
    }

    @Test func unknownLegacySpecialRecordsRemainUninterpretedAndExcluded() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        var recordIDs: [UUID] = []
        for type in [TransactionType.nonPersonalPayment, .internalTransfer, .balanceAdjustment] {
            let old = LedgerTransaction(transactionDate: .now, type: type, transactionDescription: "历史原记录",
                amountCents: 500, sourceAccountID: ids[0], destinationAccountID: ids[1], originalInput: "不能猜测")
            writer.insert(old)
            recordIDs.append(old.id)
        }
        try writer.save()
        #expect(try LegacyFinancialMigration().migrate(in: store) == 3)
        for id in recordIDs {
            let original = try record(id, in: store)
            let oldType = original.type
            #expect(original.actualAmountCents == nil)
            #expect(original.financialState == .needsReview)
            var edit = ManualTransactionDraft(transaction: original)
            edit.description = "不能借普通编辑批准"
            edit.type = .personalExpense
            edit.amountText = "5"
            edit.category = .meal
            edit.selectPayment(.account(ids[0]))
            #expect(throws: (any Error).self) { try TransactionEditor().update(id: id, draft: edit, in: store) }
            let unchanged = try record(id, in: store)
            #expect(unchanged.type == oldType)
            #expect(unchanged.amountCents == 500)
            #expect(unchanged.actualAmountCents == nil)
            #expect(unchanged.sourceAccountID == ids[0])
            #expect(unchanged.destinationAccountID == ids[1])
            #expect(unchanged.originalInput == "不能猜测")
        }
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(result.expenseCents == 0)
        #expect(result.incomeCents == 0)
        #expect(result.excludedTransactionIDs == Set(recordIDs))
    }

    @Test func existingApprovedSpecialFinancialsKeepOptionalChannelAndProvenanceWhenEdited() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let old = LedgerTransaction(transactionDate: .now, type: .internalTransfer,
            transactionDescription: "已确认历史双账户", amountCents: 500,
            sourceAccountID: ids[0], destinationAccountID: ids[1], originalInput: "原输入快照")
        let values = TransactionFinancials(actualAmountCents: 0,
            movements: [.init(accountID: ids[0], deltaCents: -500), .init(accountID: ids[1], deltaCents: 500)])
        try old.setFinancials(values, state: .approved)
        writer.insert(old)
        let raw = RawEntry(originalText: "准确的原文", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        writer.insert(raw)
        try writer.save()
        _ = try RawEntryRelationships().link(rawEntryID: raw.id, transactionIDs: [old.id], in: store)
        var edit = try LedgerReader.loadDraft(id: old.id, in: store)
        #expect(edit.usesCustomMovements)
        edit.notes = "只补说明"
        #expect(try TransactionEditor().update(id: old.id, draft: edit, in: store))
        let saved = try record(old.id, in: store)
        #expect(try saved.readFinancials() == values)
        #expect(saved.amountCents == 500)
        #expect(saved.originalInput == "原输入快照")
        #expect(saved.sourceRawEntryID == raw.id)
        #expect(saved.sourceRawEntryText == "准确的原文")
        #expect(saved.sourceRawEntryCreatedAt == raw.createdAt)
        #expect(try calculation(store).balances == [ids[0]: 9_500, ids[1]: 2_500])
        #expect(try TransactionEditor().delete(id: old.id, in: store))
        let preserved = try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first)
        #expect(preserved.linkedTransactionIDs == [old.id])
        #expect(preserved.originalText == "准确的原文")
    }

    @Test func editingSpecialValuesDoesNotApproveUnresolvedReviewOrAIStates() throws {
        let store = try container()
        let ids = try accounts(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let states: [(AIProcessingStatus, ReviewStatus, FinancialState)] = [
            (.notRequested, .notRequired, .needsReview),
            (.notRequested, .needsReview, .needsReview),
            (.pending, .approved, .approved),
            (.failed, .approved, .approved)
        ]
        var recordIDs: [UUID] = []
        for (ai, review, financialState) in states {
            let record = LedgerTransaction(transactionDate: .now, type: .nonPersonalPayment,
                transactionDescription: "未完成财务确认", amountCents: 1_000, sourceAccountID: ids[0],
                originalInput: "保留确认边界", aiProcessingStatus: ai, reviewStatus: review)
            try record.setFinancials(TransactionFinancials(actualAmountCents: 0,
                movements: [.init(accountID: ids[0], deltaCents: -1_000)], paymentMethod: .sgdAccount),
                state: financialState)
            writer.insert(record)
            recordIDs.append(record.id)
        }
        try writer.save()
        for (index, id) in recordIDs.enumerated() {
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.movementDrafts[0].amountText = "-12"
            edit.notes = "手动编辑不是候选批准"
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            let saved = try record(id, in: store)
            #expect(saved.aiProcessingStatus == states[index].0)
            #expect(saved.reviewStatus == states[index].1)
            #expect(!FinancialLedgerReader.isApproved(saved))
        }
        let result = try calculation(store)
        #expect(result.balances == [ids[0]: 10_000, ids[1]: 2_000])
        #expect(result.expenseCents == 0)
        #expect(result.incomeCents == 0)
        #expect(result.excludedTransactionIDs == Set(recordIDs))
    }

    @Test func specialTransactionsEditsAndDeletionRemainCorrectAfterDiskReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("special-lifecycle.store")
        var ids: [UUID] = []
        var savedID: UUID?
        try autoreleasepool {
            let store = try container(at: url)
            ids = try accounts(in: store)
            savedID = try ManualTransactionSaver().save(
                special(.nonPersonalPayment, [movement(ids[0], "100")]), in: store)
            _ = try ManualTransactionSaver().save(
                special(.internalTransfer, [movement(ids[0], "-50"), movement(ids[1], "50")]), in: store)
            _ = try ManualTransactionSaver().save(
                special(.balanceAdjustment, [movement(ids[1], "-3.25")]), in: store)
        }
        let id = try #require(savedID)
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try calculation(store).balances == [ids[0]: 15_000, ids[1]: 6_675])
            var edit = ManualTransactionDraft(transaction: try record(id, in: store))
            edit.movementDrafts = [movement(ids[1], "20")]
            #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        }
        try autoreleasepool {
            let store = try container(at: url)
            let result = try calculation(store)
            #expect(result.balances == [ids[0]: 5_000, ids[1]: 8_675])
            #expect(result.incomeCents == 0)
            #expect(result.expenseCents == 0)
            #expect(try count(store) == 3)
            #expect(try TransactionEditor().delete(id: id, in: store))
        }
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try calculation(store).balances == [ids[0]: 5_000, ids[1]: 6_675])
            #expect(try calculation(store).netCents == 0)
            #expect(try count(store) == 2)
        }
    }
}
