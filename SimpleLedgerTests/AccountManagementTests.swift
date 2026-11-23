import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct AccountManagementTests {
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

    private func draft(name: String = "日常银行卡", balance: String = "5.80") -> AccountDraft {
        var draft = AccountDraft()
        draft.name = name
        draft.initialBalanceText = balance
        return draft
    }

    @Test func signedOpeningAmountsParseExactlyIncludingBothBounds() throws {
        let examples: [(String, Int64)] = [
            ("0", 0), ("-0.00", 0), ("+0", 0), ("5", 500), ("5.8", 580),
            ("  -5.80\n", -580), ("+5.80", 580), ("0.01", 1),
            ("90071992547409.93", 9_007_199_254_740_993),
            ("92233720368547758.07", Int64.max), ("-92233720368547758.08", Int64.min)
        ]
        for (text, expected) in examples {
            #expect(try draft(balance: text).validatedBalance() == expected)
        }
    }

    @Test func invalidInputNeverCreatesAccountsAndFailedEditKeepsOriginal() throws {
        let store = try container()
        let invalid = ["", " ", "5.001", "5.", ".5", "--5", "+", "-", "1,000", "NaN", "1e2",
                       "５.８", "- 5", "92233720368547758.08", "-92233720368547758.09",
                       String(repeating: "9", count: 100)]
        for amount in invalid {
            #expect(throws: (any Error).self) {
                try AccountSaver().save(draft(balance: amount), in: store)
            }
        }
        #expect(throws: (any Error).self) {
            try AccountSaver().save(draft(name: " \n"), in: store)
        }
        #expect(try AccountStore.load(in: store).isEmpty)
        let id = try #require(try AccountSaver().save(draft(), in: store))
        let before = try AccountStore.load(in: store)
        #expect(throws: (any Error).self) {
            try AccountSaver().save(draft(name: "不应保存", balance: "5.001"), id: id, in: store)
        }
        #expect(try AccountStore.load(in: store) == before)
    }

    @Test func multipleBanksAndRepeatedTapKeepIndependentStableIDs() throws {
        let store = try container()
        let saver = AccountSaver()
        let firstID = try #require(try saver.save(draft(name: "同名银行卡"), in: store))
        #expect(try saver.save(draft(name: "不应重复"), in: store) == nil)
        let secondID = try #require(try AccountSaver().save(draft(name: "同名银行卡"), in: store))
        #expect(firstID != secondID)
        let accounts = try AccountStore.load(in: store)
        #expect(accounts.count == 2)
        #expect(Set(accounts.map(\.id)) == Set([firstID, secondID]))
        #expect(accounts.allSatisfy { $0.type == .bank })
        let reader = ModelContext(store)
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(try reader.fetch(FetchDescriptor<SGDAccount>()).allSatisfy { $0.currencyCode == "SGD" })
    }

    @Test func cancelledDraftAndUnrelatedPendingChangesAreNotSaved() throws {
        let store = try container()
        _ = try AccountSaver().save(draft(), in: store)
        let before = try AccountStore.load(in: store)
        let first = try #require(before.first)
        var cancelled = try #require(try accountDraft(first.groupID, in: store))
        cancelled.name = "取消的名称"
        cancelled.initialBalanceText = "999.99"
        cancelled.aliases = ["取消的别名"]
        #expect(try AccountStore.load(in: store) == before)

        let unrelatedContext = ModelContext(store)
        unrelatedContext.autosaveEnabled = false
        unrelatedContext.insert(SGDAccount(name: "未提交草稿", type: .cash))
        _ = try AccountSaver().save(draft(name: "第二张银行卡"), in: store)
        let saved = try AccountStore.load(in: store)
        #expect(saved.count == 2)
        #expect(!saved.contains { $0.name == "未提交草稿" })
        #expect(unrelatedContext.hasChanges)
        #expect(cancelled.name == "取消的名称")
    }

    @Test func failedCreateAndUpdateRollBackAndCanRetryWithoutDuplicates() throws {
        enum Failure: Error { case unavailable }
        let store = try container()
        var fail = true
        let create = AccountSaver { context in
            if fail { throw Failure.unavailable }
            try context.save()
        }
        #expect(throws: (any Error).self) { try create.save(draft(), in: store) }
        #expect(try AccountStore.load(in: store).isEmpty)
        #expect(create.savedID == nil)
        #expect(!create.isSaving)
        fail = false
        let id = try #require(try create.save(draft(), in: store))
        let before = try AccountStore.load(in: store)
        fail = true
        let edit = AccountSaver { context in
            if fail { throw Failure.unavailable }
            try context.save()
        }
        #expect(throws: (any Error).self) {
            try edit.save(draft(name: "修改后的银行", balance: "10.50"), id: id, in: store)
        }
        #expect(try AccountStore.load(in: store) == before)
        fail = false
        #expect(try edit.save(draft(name: "修改后的银行", balance: "10.50"), id: id, in: store) == id)
        #expect(try edit.save(draft(), id: id, in: store) == nil)
        let saved = try AccountStore.load(in: store)
        #expect(saved.count == 1)
        #expect(saved.first?.name == "修改后的银行")
        #expect(try accountDraft(id, in: store)?.initialBalanceText == "10.50")
    }

    @Test func missingEditTargetIsNotRecreated() throws {
        let store = try container()
        #expect(throws: (any Error).self) {
            try AccountSaver().save(draft(), id: UUID(), in: store)
        }
        #expect(try AccountStore.load(in: store).isEmpty)
    }

    @Test func renameMetadataAndOpeningCorrectionSurviveReopeningWithReferencesIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("managed-accounts.store")
        var accountID: UUID?
        let transactionID = UUID()
        let rawID = UUID()
        let aliases = ["旧别名", "保留\n换行", "  保留空白  "]
        try autoreleasepool {
            let store = try container(at: url)
            var opening = draft(balance: "92233720368547758.07")
            opening.aliases = aliases
            let id = try #require(try AccountSaver().save(opening, in: store))
            accountID = id
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            writer.insert(LedgerTransaction(
                id: transactionID, transactionDate: .now, type: .personalExpense, category: .meal,
                transactionDescription: "既有支出", amountCents: 580, sourceAccountID: id,
                originalInput: "原始文字"
            ))
            writer.insert(RawEntry(id: rawID, originalText: "保留原文"))
            try writer.save()
        }
        try autoreleasepool {
            let store = try container(at: url)
            let snapshot = try #require(try AccountStore.load(in: store).first)
            #expect(snapshot.id == accountID)
            #expect(try accountDraft(snapshot.groupID, in: store)?.initialBalanceText == "92233720368547758.07")
            var edited = try #require(try accountDraft(snapshot.groupID, in: store))
            edited.name = "更正后的账户"
            try edited.setType(.other)
            edited.initialBalanceText = "0.01" // 3.0: a new negative opening is refused
            #expect(try AccountSaver().save(edited, id: snapshot.id, in: store) == accountID)
        }
        try autoreleasepool {
            let store = try container(at: url)
            let snapshot = try #require(try AccountStore.load(in: store).first)
            #expect(snapshot.id == accountID)
            #expect(snapshot.name == "更正后的账户")
            #expect(snapshot.type == .other)
            #expect(snapshot.aliases == aliases)
            #expect(try accountDraft(snapshot.groupID, in: store)?.validatedBalance() == 1)
            let reader = ModelContext(store)
            let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
            let transaction = try #require(transactions.first)
            #expect(transactions.count == 1)
            #expect(transaction.id == transactionID)
            #expect(transaction.sourceAccountID == accountID)
            #expect(transaction.destinationAccountID == nil)
            #expect(transaction.amountCents == 580)
            #expect(transaction.originalInput == "原始文字")
            let raw = try #require(try reader.fetch(FetchDescriptor<RawEntry>()).first)
            #expect(raw.id == rawID)
            #expect(raw.originalText == "保留原文")
            var aliasesEdit = try #require(try accountDraft(snapshot.groupID, in: store))
            aliasesEdit.aliases = ["新别名", "备用"]
            _ = try AccountSaver().save(aliasesEdit, id: snapshot.id, in: store)
        }
        try autoreleasepool {
            let store = try container(at: url)
            let saved = try AccountStore.load(in: store)
            #expect(saved.count == 1)
            #expect(saved.first?.id == accountID)
            #expect(saved.first?.aliases == ["新别名", "备用"])
        }
    }
}
