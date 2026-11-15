import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Stage 17: verify the persisted boundary, not only the migration's field mapping.
@MainActor
struct FinancialIntegrityMigrationTests {
    private let bank = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
    private let cash = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
    private let missing = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
    private let date = Date(timeIntervalSince1970: 1_700_000_123.125)

    private func container(at url: URL, legacy: Bool = false) throws -> ModelContainer {
        let schema = legacy
            ? Schema([Item.self, Stage14StoredModels.LedgerTransaction.self, RawEntry.self, SGDAccount.self])
            : Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    private func withStoreURL(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("stage17-integrity.store"))
    }

    private func record(id: UUID = UUID(), account: UUID? = nil) throws -> LedgerTransaction {
        let value = LedgerTransaction(id: id, transactionDate: date, type: .personalExpense,
            category: .meal, transactionDescription: "确定性财务验证", amountCents: 580,
            sourceAccountID: account, originalInput: "  保留旧输入\n不重新生成  ", createdAt: date)
        try value.setFinancials(TransactionFinancials(actualAmountCents: -580,
            movements: account.map { [.init(accountID: $0, deltaCents: -580)] } ?? [],
            paymentMethod: account == nil ? nil : .sgdAccount), state: .approved)
        return value
    }

    private func storedFinancialColumns(_ row: LedgerTransaction) -> [String?] {
        [row.financialVersion.map { String($0) }, row.actualAmountCents.map { String($0) },
         row.movement1AccountID?.uuidString, row.movement1DeltaCents.map { String($0) },
         row.movement2AccountID?.uuidString, row.movement2DeltaCents.map { String($0) },
         row.paymentMethodRawValue, row.financialStateRawValue, row.financialReviewReason]
    }

    @Test func migratedHistoricalLedgerCalculatesCorrectlyAndEditsNeverResurrectDeletedInfluence() throws {
        let ids = (1...8).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let rawID = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
        let original = "  旧账原文\n保留精确创建时间  "
        let source = RawEntrySourceSnapshot(id: rawID, originalText: original, createdAt: date)
        try withStoreURL { url in
            try autoreleasepool {
                let store = try container(at: url, legacy: true)
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                writer.insert(SGDAccount(id: bank, name: "银行", type: .bank, initialBalanceCents: 10_000))
                writer.insert(SGDAccount(id: cash, name: "现金", type: .cash, initialBalanceCents: 2_000))
                writer.insert(RawEntry(id: rawID, originalText: original, createdAt: date,
                    status: .succeeded, linkedTransactionIDs: ids, updatedAt: date))
                let amounts: [Int64] = [580, 50_000, 800, 1_200, 580, 5_000, -100, 200]
                let types: [TransactionType] = [.personalExpense, .personalIncome, .personalExpense,
                    .nonPersonalPayment, .personalExpense, .internalTransfer, .balanceAdjustment, .personalExpense]
                for index in ids.indices {
                    let category: TransactionCategory? = index == 1 ? .familyTransfer
                        : [0, 2, 4, 7].contains(index) ? .meal : nil
                    let sourceAccount: UUID? = index == 7 ? missing
                        : [0, 3, 4, 5].contains(index) ? bank : nil
                    let destination: UUID? = index == 1 ? bank : [5, 6].contains(index) ? cash : nil
                    writer.insert(Stage14StoredModels.LedgerTransaction(id: ids[index],
                        transactionDate: date, type: types[index], category: category,
                        transactionDescription: "旧记录 \(index)", amountCents: amounts[index],
                        sourceAccountID: sourceAccount, destinationAccountID: destination,
                        originalInput: original, aiProcessingStatus: index == 4 ? .succeeded : .notRequested,
                        reviewStatus: index == 4 ? .approved : .notRequired,
                        createdAt: date, modifiedAt: date, source: source))
                }
                try writer.save()
            }
            try autoreleasepool {
                let store = try container(at: url)
                // Merely opening the extended schema is not financial approval.
                let before = try FinancialLedgerReader.load(in: store)
                #expect(before.balances == [bank: 10_000, cash: 2_000])
                #expect(before.excludedTransactionIDs == Set(ids))
                #expect(before.incomeCents == 0 && before.expenseCents == 0)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 8)
            }
            for _ in 0..<3 {
                try autoreleasepool {
                    let store = try container(at: url)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                    let totals = try FinancialLedgerReader.load(in: store)
                    // Only bank expense 5.80, bank income 500 and unspecified expense 8 are certain.
                    #expect(totals.balances == [bank: 59_420, cash: 2_000])
                    #expect(totals.incomeCents == 50_000)
                    #expect(totals.expenseCents == 1_380)
                    #expect(totals.netCents == 48_620)
                    #expect(totals.excludedTransactionIDs == Set(ids[3...]))
                    let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
                    #expect(rows.count == 8)
                    #expect(rows.allSatisfy { $0.originalInput == original && $0.createdAt == date && $0.modifiedAt == date })
                    #expect(rows.allSatisfy { $0.rawEntrySource == source })
                }
            }
            try autoreleasepool {
                let store = try container(at: url)
                let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
                let expense = try #require(rows.first { $0.id == ids[0] })
                var edit = ManualTransactionDraft(transaction: expense)
                edit.amountText = "8.00"
                edit.accountSelection = .rmb
                #expect(try TransactionEditor().update(id: expense.id, draft: edit, in: store))
                #expect(try TransactionEditor().delete(id: ids[1], in: store))
            }
            for _ in 0..<2 {
                try autoreleasepool {
                    let store = try container(at: url)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                    let totals = try FinancialLedgerReader.load(in: store)
                    #expect(totals.balances == [bank: 10_000, cash: 2_000])
                    #expect(totals.incomeCents == 0 && totals.expenseCents == 1_600 && totals.netCents == -1_600)
                    #expect(totals.excludedTransactionIDs == Set(ids[3...]))
                    let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
                    #expect(rows.count == 7)
                    #expect(!rows.contains { $0.id == ids[1] })
                    let expense = try #require(rows.first { $0.id == ids[0] })
                    #expect(expense.originalInput == original && expense.createdAt == date)
                    #expect(expense.rawEntrySource == source)
                    #expect(try expense.readFinancials() == TransactionFinancials(
                        actualAmountCents: -800, movements: [], paymentMethod: .rmb))
                    let raw = try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first)
                    #expect(raw.id == rawID && raw.originalText == original && raw.createdAt == date)
                    #expect(raw.status == .succeeded && raw.linkedTransactionIDs == ids)
                }
            }
        }
    }

    @Test func allPersistedStatusCombinationsRequireIndependentFinancialApproval() throws {
        try withStoreURL { url in
            var expectedExcluded: Set<UUID> = []
            try autoreleasepool {
                let store = try container(at: url)
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                writer.insert(SGDAccount(id: bank, name: "银行", type: .bank, initialBalanceCents: 10_000))
                for ai in AIProcessingStatus.allCases {
                    for review in ReviewStatus.allCases {
                        for state in [FinancialState.approved, .needsReview] {
                            let row = try record(account: bank)
                            row.aiProcessingStatus = ai
                            row.reviewStatus = review
                            try row.setFinancials(TransactionFinancials(actualAmountCents: -1,
                                movements: [.init(accountID: bank, deltaCents: -2)], paymentMethod: .sgdAccount), state: state)
                            writer.insert(row)
                            // Explicit allowlist: the old status alone is never sufficient.
                            if state != .approved || ![AIProcessingStatus.notRequested, .succeeded].contains(ai)
                                || ![ReviewStatus.notRequired, .approved].contains(review) {
                                expectedExcluded.insert(row.id)
                            }
                        }
                    }
                }
                try writer.save()
            }
            for _ in 0..<2 {
                try autoreleasepool {
                    let store = try container(at: url)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                    let totals = try FinancialLedgerReader.load(in: store)
                    #expect(totals.balances == [bank: 9_992])
                    #expect(totals.incomeCents == 0 && totals.expenseCents == 4 && totals.netCents == -4)
                    #expect(totals.excludedTransactionIDs == expectedExcluded)
                    #expect(expectedExcluded.count == 36)
                    #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 40)
                }
            }
        }
    }

    @Test func malformedApprovedStoredFieldsFailClosedAfterReopening() throws {
        // Deliberately bypass the validated application setter only in temporary stores.
        // PersistentModel.setValue is the SDK's backing-field API; production writes
        // continue to use setFinancials. Each row is read back after releasing its store.
        let mutations: [(LedgerTransaction) -> Void] = [
            { $0.setValue(forKey: \.actualAmountCents, to: nil as Int64?) },
            { $0.setValue(forKey: \.movement1AccountID, to: nil as UUID?) },
            { $0.setValue(forKey: \.movement1DeltaCents, to: nil as Int64?) },
            { row in
                row.setValue(forKey: \.movement1AccountID, to: nil as UUID?)
                row.setValue(forKey: \.movement1DeltaCents, to: nil as Int64?)
                row.setValue(forKey: \.movement2AccountID, to: cash)
                row.setValue(forKey: \.movement2DeltaCents, to: 580)
            },
            { $0.setValue(forKey: \.paymentMethodRawValue, to: "future-channel") },
            { row in
                row.setValue(forKey: \.movement2AccountID, to: bank)
                row.setValue(forKey: \.movement2DeltaCents, to: 580)
            },
            { $0.setValue(forKey: \.movement1AccountID, to: missing) },
            { $0.setValue(forKey: \.paymentMethodRawValue, to: PaymentMethod.rmb.rawValue) },
            { row in
                row.setValue(forKey: \.movement1AccountID, to: nil as UUID?)
                row.setValue(forKey: \.movement1DeltaCents, to: nil as Int64?)
            }
        ]
        for mutate in mutations {
            try withStoreURL { url in
                try autoreleasepool {
                    let store = try container(at: url)
                    let writer = ModelContext(store)
                    writer.autosaveEnabled = false
                    writer.insert(SGDAccount(id: bank, name: "银行", type: .bank, initialBalanceCents: 10_000))
                    writer.insert(SGDAccount(id: cash, name: "现金", type: .cash, initialBalanceCents: 2_000))
                    writer.insert(try record(account: bank))
                    let malformed = try record(account: bank)
                    mutate(malformed)
                    writer.insert(malformed)
                    try writer.save()
                }
                try autoreleasepool {
                    let store = try container(at: url)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                    #expect(throws: FinancialError.self) { try FinancialLedgerReader.load(in: store) }
                    #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
                    let accounts = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
                    #expect(accounts.first { $0.id == bank }?.initialBalanceCents == 10_000)
                    #expect(accounts.first { $0.id == cash }?.initialBalanceCents == 2_000)
                }
            }
        }
    }

    @Test func unknownStoredVersionsAndApprovalStatesRemainExcludedAndUntouched() throws {
        try withStoreURL { url in
            var excluded: Set<UUID> = []
            try autoreleasepool {
                let store = try container(at: url)
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                writer.insert(SGDAccount(id: bank, name: "银行", type: .bank, initialBalanceCents: 10_000))
                writer.insert(try record(account: bank))
                for version in [-1, 0, 2, Int.max] {
                    let row = try record(account: missing)
                    row.setValue(forKey: \.financialVersion, to: version)
                    writer.insert(row)
                    excluded.insert(row.id)
                }
                let unknownStates: [String?] = [nil, "", "future-approved"]
                for state in unknownStates {
                    let row = try record(account: missing)
                    row.setValue(forKey: \.financialStateRawValue, to: state)
                    writer.insert(row)
                    excluded.insert(row.id)
                }
                try writer.save()
            }
            for _ in 0..<3 {
                try autoreleasepool {
                    let store = try container(at: url)
                    var writes = 0
                    #expect(try LegacyFinancialMigration(persist: { context in
                        writes += 1
                        try context.save()
                    }).migrate(in: store) == 0)
                    #expect(writes == 0)
                    let totals = try FinancialLedgerReader.load(in: store)
                    #expect(totals.balances == [bank: 9_420])
                    #expect(totals.expenseCents == 580 && totals.incomeCents == 0 && totals.netCents == -580)
                    #expect(totals.excludedTransactionIDs == excluded)
                    let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
                    #expect(rows.count == 8)
                    #expect(Set(rows.compactMap(\.financialVersion)) == [-1, 0, 1, 2, Int.max])
                    #expect(rows.filter { $0.financialStateRawValue == "future-approved" }.count == 1)
                    #expect(rows.filter { $0.financialStateRawValue == nil }.count == 1)
                }
            }
        }
    }

    @Test func metadataEditsCannotDowngradeUnknownVersionsOrRepairMalformedFinancialsByGuessing() throws {
        let mutations: [(LedgerTransaction) -> Void] = [
            { $0.setValue(forKey: \.financialVersion, to: 2) },
            { $0.setValue(forKey: \.actualAmountCents, to: nil as Int64?) },
            { $0.setValue(forKey: \.paymentMethodRawValue, to: "unknown-channel") },
            { $0.setValue(forKey: \.financialStateRawValue, to: "unknown-approval") },
            { row in
                row.markFinancialReview("保留尚未解决的金额")
                row.setValue(forKey: \.paymentMethodRawValue, to: "unknown-channel")
            }
        ]
        for mutate in mutations {
            try withStoreURL { url in
                try autoreleasepool {
                    let store = try container(at: url)
                    let writer = ModelContext(store)
                    writer.autosaveEnabled = false
                    let row = try record()
                    // The legacy 5.80 must never replace independently stored 8.50.
                    try row.setFinancials(TransactionFinancials(actualAmountCents: -850,
                        movements: [], paymentMethod: .rmb), state: .approved)
                    mutate(row)
                    writer.insert(row)
                    try writer.save()
                }
                try autoreleasepool {
                    let store = try container(at: url)
                    let before = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
                    let actual = before.actualAmountCents
                    let version = before.financialVersion
                    let state = before.financialStateRawValue
                    let method = before.paymentMethodRawValue
                    let reason = before.financialReviewReason
                    var edit = ManualTransactionDraft(transaction: before)
                    edit.notes = "只改备注，不授权重新解释金额或批准"
                    #expect(!ManualTransactionDraft.canEditFinancials(before))
                    #expect(throws: TransactionEditError.self) {
                        try LedgerReader.loadDraft(id: before.id, in: store)
                    }
                    // Bypassing the list's guard with a caller-created draft
                    // must not turn the edit service into a repair/approval path.
                    #expect(throws: TransactionEditError.self) {
                        try TransactionEditor().update(id: before.id, draft: edit, in: store)
                    }
                    let after = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
                    #expect(after.id == before.id && after.amountCents == 580)
                    #expect(after.actualAmountCents == actual && after.financialVersion == version)
                    #expect(after.financialStateRawValue == state && after.paymentMethodRawValue == method)
                    #expect(after.financialReviewReason == reason)
                    #expect(after.notes == nil && after.modifiedAt == date)
                    #expect(after.originalInput == before.originalInput && after.createdAt == date)
                    #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                }
            }
        }
    }

    @Test func missingVersionWithPartialFinancialMetadataIsPreservedInsteadOfMigratedAsLegacy() throws {
        try withStoreURL { url in
            var partialValues: [UUID: [String?]] = [:]
            var genuineLegacyID: UUID?
            try autoreleasepool {
                let store = try container(at: url)
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                // Only this row has genuinely pre-financial-schema columns.
                let genuine = LedgerTransaction(transactionDate: date, type: .personalExpense,
                    category: .meal, transactionDescription: "真正的旧账", amountCents: 580,
                    originalInput: "旧输入", createdAt: date)
                genuineLegacyID = genuine.id
                writer.insert(genuine)
                let value = try record()
                try value.setFinancials(TransactionFinancials(actualAmountCents: -850,
                    movements: [], paymentMethod: .rmb), state: .approved)
                value.setValue(forKey: \.financialVersion, to: nil as Int?)
                writer.insert(value)
                partialValues[value.id] = storedFinancialColumns(value)

                let mutations: [(LedgerTransaction) -> Void] = [
                    { $0.setValue(forKey: \.financialStateRawValue, to: "unknown-approval") },
                    { $0.setValue(forKey: \.movement1DeltaCents, to: -1_200) },
                    { $0.setValue(forKey: \.financialReviewReason, to: "必须保留的已有复核说明") }
                ]
                for mutate in mutations {
                    let row = LedgerTransaction(transactionDate: date, type: .personalExpense,
                        category: .meal, transactionDescription: "版本信息不完整", amountCents: 580,
                        originalInput: "旧输入", createdAt: date)
                    mutate(row)
                    writer.insert(row)
                    partialValues[row.id] = storedFinancialColumns(row)
                }
                try writer.save()
            }
            for pass in 0..<3 {
                try autoreleasepool {
                    let store = try container(at: url)
                    var writes = 0
                    let migrated = try LegacyFinancialMigration(persist: { context in
                        writes += 1
                        try context.save()
                    }).migrate(in: store)
                    #expect(migrated == (pass == 0 ? 1 : 0))
                    #expect(writes == (pass == 0 ? 1 : 0))
                    let totals = try FinancialLedgerReader.load(in: store)
                    #expect(totals.balances.isEmpty)
                    #expect(totals.incomeCents == 0 && totals.expenseCents == 580 && totals.netCents == -580)
                    #expect(totals.excludedTransactionIDs == Set(partialValues.keys))
                    let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
                    #expect(rows.count == 5)
                    let genuine = try #require(rows.first { $0.id == genuineLegacyID })
                    #expect(genuine.financialVersion == 1 && genuine.actualAmountCents == -580)
                    for row in rows where partialValues[row.id] != nil {
                        #expect(storedFinancialColumns(row) == partialValues[row.id])
                        #expect(row.amountCents == 580 && row.createdAt == date && row.modifiedAt == date)
                        #expect(LedgerPresentation.financialStatusText(for: row) == "待核对 · 未计入统计")
                        #expect(!ManualTransactionDraft.canEditFinancials(row))
                        #expect(throws: TransactionEditError.self) {
                            try LedgerReader.loadDraft(id: row.id, in: store)
                        }
                        var edit = ManualTransactionDraft(transaction: row)
                        edit.notes = "只改备注"
                        #expect(throws: TransactionEditError.self) {
                            try TransactionEditor().update(id: row.id, draft: edit, in: store)
                        }
                    }
                }
            }
        }
    }

    @Test func genuineMigratedReviewRecordStaysExcludedUntilExplicitAccountResolution() throws {
        try withStoreURL { url in
            var recordID: UUID?
            try autoreleasepool {
                let store = try container(at: url, legacy: true)
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                writer.insert(SGDAccount(id: bank, name: "真实银行", type: .bank, initialBalanceCents: 10_000))
                let old = Stage14StoredModels.LedgerTransaction(transactionDate: date,
                    type: .personalExpense, category: .meal, transactionDescription: "旧账户无法识别",
                    amountCents: 580, sourceAccountID: missing, originalInput: "不能猜旧账户", createdAt: date)
                writer.insert(old)
                recordID = old.id
                try writer.save()
            }
            let id = try #require(recordID)
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 1)
                var edit = try LedgerReader.loadDraft(id: id, in: store)
                #expect(edit.accountSelection == .keepExisting)
                #expect(edit.originalFinancials == nil)
                edit.notes = "只补备注，旧账户仍未知"
                #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
                let saved = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
                #expect(saved.financialState == .needsReview && saved.actualAmountCents == nil)
                #expect(saved.sourceAccountID == missing && saved.movement1AccountID == nil)
                let totals = try FinancialLedgerReader.load(in: store)
                #expect(totals.balances == [bank: 10_000] && totals.expenseCents == 0)
                #expect(totals.excludedTransactionIDs == [id])
            }
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                var edit = try LedgerReader.loadDraft(id: id, in: store)
                #expect(edit.accountSelection == .keepExisting)
                edit.selectPayment(.account(bank))
                #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
            }
            try autoreleasepool {
                let store = try container(at: url)
                #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
                let saved = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
                #expect(saved.id == id && saved.originalInput == "不能猜旧账户" && saved.createdAt == date)
                #expect(saved.financialState == .approved && saved.financialReviewReason == nil)
                #expect(saved.sourceAccountID == bank && saved.destinationAccountID == nil)
                #expect(try saved.readFinancials() == TransactionFinancials(actualAmountCents: -580,
                    movements: [.init(accountID: bank, deltaCents: -580)], paymentMethod: .sgdAccount))
                let totals = try FinancialLedgerReader.load(in: store)
                #expect(totals.balances == [bank: 9_420])
                #expect(totals.expenseCents == 580 && totals.incomeCents == 0 && totals.netCents == -580)
                #expect(totals.excludedTransactionIDs.isEmpty)
                #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
            }
        }
    }
}
