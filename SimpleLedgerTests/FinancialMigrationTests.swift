import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialMigrationTests {
    private func container(at url: URL, legacy: Bool = false) throws -> ModelContainer {
        let schema = legacy
            ? Schema([Item.self, Stage14StoredModels.LedgerTransaction.self, RawEntry.self, SGDAccount.self])
            : Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    private func withLegacyStore(_ body: (URL, Fixture) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage14-financial-upgrade.store")
        let fixture = Fixture()
        try autoreleasepool {
            let store = try container(at: url, legacy: true)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            fixture.insert(into: writer)
            try writer.save()
        }
        try body(url, fixture)
    }

    @Test func frozenStage14SchemaUpgradesAllFieldsAndFinancialsSurviveRepeatedReopening() throws {
        try withLegacyStore { url, fixture in
            try autoreleasepool {
                let store = try container(at: url)
                let reader = ModelContext(store)
                try fixture.verifyOriginalFields(in: reader)
                let before = try reader.fetch(FetchDescriptor<LedgerTransaction>())
                #expect(before.allSatisfy { $0.financialVersion == nil && $0.actualAmountCents == nil })
                #expect(try LegacyFinancialMigration().migrate(in: store) == fixture.cases.count)
                try fixture.verifyOriginalFields(in: ModelContext(store))
                try fixture.verifyFinancials(in: ModelContext(store))
            }
            for _ in 0..<2 {
                try autoreleasepool {
                    let reopened = try container(at: url)
                    var saves = 0
                    let migration = LegacyFinancialMigration { context in
                        saves += 1
                        try context.save()
                    }
                    #expect(try migration.migrate(in: reopened) == 0)
                    #expect(saves == 0)
                    try fixture.verifyOriginalFields(in: ModelContext(reopened))
                    try fixture.verifyFinancials(in: ModelContext(reopened))
                }
            }
        }
    }

    @Test func migrationFailureRollsBackWholeBatchAndRetryDoesNotSaveOtherContextDrafts() throws {
        enum Failure: Error { case injected }
        try withLegacyStore { url, fixture in
            let store = try container(at: url)
            let other = ModelContext(store)
            other.autosaveEnabled = false
            let unsavedRaw = RawEntry(originalText: "其他页面尚未保存的输入")
            other.insert(unsavedRaw)
            // An unsaved account must not make an unresolved historical UUID valid.
            other.insert(SGDAccount(id: fixture.missingAccount, name: "未保存账户", type: .bank))

            var shouldFail = true
            var saves = 0
            let migration = LegacyFinancialMigration { context in
                saves += 1
                if shouldFail { throw Failure.injected }
                try context.save()
            }
            #expect(throws: Failure.self) { try migration.migrate(in: store) }
            let afterFailure = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
            #expect(afterFailure.allSatisfy { $0.financialVersion == nil && $0.actualAmountCents == nil })
            try fixture.verifyOriginalFields(in: ModelContext(store))
            #expect(other.hasChanges)

            shouldFail = false
            #expect(try migration.migrate(in: store) == fixture.cases.count)
            #expect(try migration.migrate(in: store) == 0)
            #expect(saves == 2)
            try fixture.verifyOriginalFields(in: ModelContext(store))
            try fixture.verifyFinancials(in: ModelContext(store))
            #expect(other.hasChanges)
            #expect(unsavedRaw.originalText == "其他页面尚未保存的输入")
            other.rollback()
        }
    }

    @Test func migrationNeverOverwritesNewFinancialsOrReinterpretsPreviouslyReviewedRecords() throws {
        try withLegacyStore { url, fixture in
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            let entries = try writer.fetch(FetchDescriptor<LedgerTransaction>())
            let changed = try #require(entries.first { $0.id == fixture.cases[0].id })
            let explicit = TransactionFinancials(actualAmountCents: -800, movements: [], paymentMethod: .rmb)
            try changed.setFinancials(explicit, state: .approved)
            let review = try #require(entries.first { $0.id == fixture.cases[1].id })
            review.markFinancialReview("保留用户尚未完成的复核")
            try writer.save()

            #expect(try LegacyFinancialMigration().migrate(in: store) == fixture.cases.count - 2)
            let read = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
            let changedAgain = try #require(read.first { $0.id == changed.id })
            #expect(try changedAgain.readFinancials() == explicit)
            let reviewAgain = try #require(read.first { $0.id == review.id })
            #expect(reviewAgain.financialState == .needsReview)
            #expect(reviewAgain.financialReviewReason == "保留用户尚未完成的复核")
            #expect(reviewAgain.actualAmountCents == nil)
            try fixture.verifyOriginalFields(in: ModelContext(store))

            // The once-missing account becoming available is not user approval.
            let accountWriter = ModelContext(store)
            accountWriter.autosaveEnabled = false
            accountWriter.insert(SGDAccount(id: fixture.missingAccount, name: "后来建立", type: .bank))
            try accountWriter.save()
            #expect(try LegacyFinancialMigration().migrate(in: store) == 0)
            let unresolvedID = try #require(fixture.cases.first { $0.name == "未知账户" }).id
            let after = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
            let unresolved = try #require(after.first { $0.id == unresolvedID })
            #expect(unresolved.financialState == .needsReview)
            #expect(unresolved.actualAmountCents == nil)
        }
    }

    @Test func emptyStoreMigrationDoesNotCreateAccountsTransactionsOrWrite() throws {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let store = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        var saves = 0
        let migration = LegacyFinancialMigration { _ in saves += 1 }
        #expect(try migration.migrate(in: store) == 0)
        #expect(saves == 0)
        let reader = ModelContext(store)
        #expect(try reader.fetchCount(FetchDescriptor<SGDAccount>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @MainActor
    private struct LegacyCase {
        let id = UUID()
        var name: String
        var type: TransactionType = .personalExpense
        var category: TransactionCategory? = .meal
        var amount: Int64 = 580
        var source: UUID?
        var destination: UUID?
        var ai: AIProcessingStatus = .notRequested
        var review: ReviewStatus = .notRequired
        var expectedActual: Int64?
        var expectedAccount: UUID?
    }

    @MainActor
    private struct Fixture {
        let bank = UUID(), cash = UUID(), missingAccount = UUID()
        let rawID = UUID(), deletedRawID = UUID(), missingTransactionID = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let modified = Date(timeIntervalSince1970: 1_793_562_140.625)
        let rawText = "  原文保留\n中文 🥤  "
        let large: Int64 = 9_007_199_254_740_993
        var cases: [LegacyCase] = []

        init() {
            cases = [
                LegacyCase(name: "普通支出", source: bank, expectedActual: -580, expectedAccount: bank),
                LegacyCase(name: "普通收入", type: .personalIncome, category: .familyTransfer,
                           amount: 1250, destination: cash, expectedActual: 1250, expectedAccount: cash),
                LegacyCase(name: "未指定精确大数", amount: large, expectedActual: -large),
                LegacyCase(name: "最大支出", amount: Int64.max, expectedActual: -Int64.max),
                LegacyCase(name: "最大收入", type: .personalIncome, category: .otherIncome,
                           amount: Int64.max, review: .approved, expectedActual: Int64.max),
                LegacyCase(name: "零旧金额", amount: 0),
                LegacyCase(name: "负旧金额", amount: -580),
                LegacyCase(name: "最小旧金额", amount: Int64.min),
                LegacyCase(name: "缺失分类", category: nil),
                LegacyCase(name: "分类不符", category: .familyTransfer),
                LegacyCase(name: "双向账户", source: bank, destination: cash),
                LegacyCase(name: "支出方向异常", destination: bank),
                LegacyCase(name: "收入方向异常", type: .personalIncome, category: .otherIncome, source: cash),
                LegacyCase(name: "未知账户", source: missingAccount),
                LegacyCase(name: "旧代付", type: .nonPersonalPayment, source: bank),
                LegacyCase(name: "旧转账", type: .internalTransfer, category: nil, source: bank, destination: cash),
                LegacyCase(name: "旧调整", type: .balanceAdjustment, category: nil, amount: -500, destination: cash),
                LegacyCase(name: "旧待处理", ai: .pending),
                LegacyCase(name: "旧处理中", ai: .processing),
                LegacyCase(name: "AI成功未批准", ai: .succeeded),
                LegacyCase(name: "AI成功旧approved不当凭据", ai: .succeeded, review: .approved),
                LegacyCase(name: "旧失败", ai: .failed),
                LegacyCase(name: "旧待复核", review: .needsReview),
                LegacyCase(name: "旧拒绝", review: .rejected)
            ]
        }

        func sourceSnapshot(at index: Int) -> RawEntrySourceSnapshot? {
            if index == 2 { return nil }
            return RawEntrySourceSnapshot(id: index.isMultiple(of: 2) ? rawID : deletedRawID,
                                          originalText: rawText, createdAt: created)
        }

        func insert(into context: ModelContext) {
            context.insert(Item(timestamp: created))
            context.insert(SGDAccount(id: bank, name: "银行卡", type: .bank,
                                      aliases: ["工资卡"], initialBalanceCents: large))
            context.insert(SGDAccount(id: cash, name: "现金", type: .cash, initialBalanceCents: Int64.min))
            context.insert(RawEntry(id: rawID, originalText: rawText, createdAt: created,
                                    status: .succeeded, linkedTransactionIDs: cases.map(\.id) + [missingTransactionID],
                                    errorMessage: "保留历史错误", updatedAt: modified))
            for (index, entry) in cases.enumerated() {
                context.insert(Stage14StoredModels.LedgerTransaction(
                    id: entry.id, transactionDate: created, type: entry.type, category: entry.category,
                    transactionDescription: entry.name, merchantOrLocation: index == 0 ? nil : "食阁",
                    amountCents: entry.amount, sourceAccountID: entry.source, destinationAccountID: entry.destination,
                    notes: index == 0 ? nil : "备注 \(index)", originalInput: "  旧输入 \(index)\n保留  ",
                    aiProcessingStatus: entry.ai, reviewStatus: entry.review,
                    settlementStatus: index == 0 ? nil : .partiallySettled,
                    createdAt: created, modifiedAt: modified, source: sourceSnapshot(at: index)
                ))
            }
        }

        func verifyOriginalFields(in context: ModelContext) throws {
            let saved = try context.fetch(FetchDescriptor<LedgerTransaction>())
            #expect(saved.count == cases.count)
            for (index, entry) in cases.enumerated() {
                let record = try #require(saved.first { $0.id == entry.id })
                #expect(record.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(record.type == entry.type)
                #expect(record.category == entry.category)
                #expect(record.transactionDescription == entry.name)
                #expect(record.merchantOrLocation == (index == 0 ? nil : "食阁"))
                #expect(record.amountCents == entry.amount)
                #expect(record.sourceAccountID == entry.source)
                #expect(record.destinationAccountID == entry.destination)
                #expect(record.notes == (index == 0 ? nil : "备注 \(index)"))
                #expect(record.originalInput == "  旧输入 \(index)\n保留  ")
                #expect(record.aiProcessingStatus == entry.ai)
                #expect(record.reviewStatus == entry.review)
                #expect(record.settlementStatus == (index == 0 ? nil : .partiallySettled))
                #expect(record.createdAt == created)
                #expect(record.modifiedAt == modified)
                let source = sourceSnapshot(at: index)
                #expect(record.sourceRawEntryID == source?.id)
                #expect(record.sourceRawEntryText == source?.originalText)
                #expect(record.sourceRawEntryCreatedAt == source?.createdAt)
            }
            let raw = try context.fetch(FetchDescriptor<RawEntry>())
            #expect(raw.count == 1)
            let source = try #require(raw.first)
            #expect(source.id == rawID)
            #expect(source.originalText == rawText)
            #expect(source.createdAt == created)
            #expect(source.updatedAt == modified)
            #expect(source.status == .succeeded)
            #expect(source.errorMessage == "保留历史错误")
            #expect(source.linkedTransactionIDs == cases.map(\.id) + [missingTransactionID])
            #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
            let accounts = try context.fetch(FetchDescriptor<SGDAccount>())
            #expect(accounts.count == 2)
            let savedBank = try #require(accounts.first { $0.id == bank })
            #expect(savedBank.name == "银行卡")
            #expect(savedBank.type == .bank)
            #expect(savedBank.aliases == ["工资卡"])
            #expect(savedBank.initialBalanceCents == large)
            let savedCash = try #require(accounts.first { $0.id == cash })
            #expect(savedCash.name == "现金")
            #expect(savedCash.type == .cash)
            #expect(savedCash.aliases.isEmpty)
            #expect(savedCash.initialBalanceCents == Int64.min)
        }

        func verifyFinancials(in context: ModelContext) throws {
            let saved = try context.fetch(FetchDescriptor<LedgerTransaction>())
            for entry in cases {
                let record = try #require(saved.first { $0.id == entry.id })
                #expect(record.financialVersion == 1)
                if let actual = entry.expectedActual {
                    #expect(record.financialState == .approved)
                    #expect(record.financialReviewReason == nil)
                    let movements = entry.expectedAccount.map {
                        [AccountMovement(accountID: $0, deltaCents: actual)]
                    } ?? []
                    #expect(try record.readFinancials() == TransactionFinancials(
                        actualAmountCents: actual, movements: movements,
                        paymentMethod: entry.expectedAccount == nil ? nil : .sgdAccount
                    ))
                } else {
                    #expect(record.financialState == .needsReview)
                    #expect(record.actualAmountCents == nil)
                    #expect(record.financialReviewReason?.isEmpty == false)
                    #expect(throws: (any Error).self) { try record.readFinancials() }
                }
            }
        }
    }
}
