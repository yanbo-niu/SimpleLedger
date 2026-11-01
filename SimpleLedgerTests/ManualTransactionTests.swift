import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct ManualTransactionTests {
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

    private func expense() -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.amountText = "5.8"
        draft.description = "午餐"
        return draft
    }

    private func records(in store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
    }

    @Test func decimalAmountsParseAndFormatExactly() throws {
        let examples: [(String, Int64, String)] = [
            ("5", 500, "5.00"), ("5.8", 580, "5.80"),
            ("5.80", 580, "5.80"), ("12.50", 1250, "12.50"),
            ("0.01", 1, "0.01"), (" 5.80 \n", 580, "5.80"),
            ("92233720368547758.07", Int64.max, "92233720368547758.07")
        ]
        for (input, cents, formatted) in examples {
            #expect(try SGDAmount.parse(input) == cents)
            #expect(SGDAmount.formatted(cents) == formatted)
        }
        #expect(SGDAmount.formatted(0) == "0.00")
        #expect(SGDAmount.formatted(-580) == "-5.80")
        #expect(SGDAmount.formatted(Int64.min) == "-92233720368547758.08")
    }

    @Test func invalidAndOverflowAmountsNeverCreateRecords() throws {
        let store = try container()
        let invalid = [
            "", " ", "0", "0.00", "-5.80", "+5", "5.800", "5.", ".5",
            "1,000", "1e2", "NaN", "5 8", "５.８", "5..8",
            "92233720368547758.08", "92233720368547759", String(repeating: "9", count: 100)
        ]
        for amount in invalid {
            #expect(throws: (any Error).self) { try SGDAmount.parse(amount) }
            var draft = expense()
            draft.amountText = amount
            #expect(throws: (any Error).self) {
                try ManualTransactionSaver().save(draft, in: store)
            }
        }
        #expect(try records(in: store).isEmpty)
    }

    @Test func expenseSavesExactCentsAndBlankOptionalFields() throws {
        let store = try container()
        var draft = expense()
        draft.description = "  午餐\n"
        draft.merchantOrLocation = "  "
        draft.notes = "\n"
        draft.date = try #require(ISO8601DateFormatter().date(from: "2026-10-31T23:30:00Z"))
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))
        let saved = try #require(try records(in: store).first)
        #expect(saved.id == id)
        #expect(saved.amountCents == 580)
        #expect(saved.type == .personalExpense)
        #expect(saved.category == .meal)
        #expect(saved.transactionDescription == "午餐")
        #expect(saved.merchantOrLocation == nil)
        #expect(saved.notes == nil)
        #expect(saved.sourceAccountID == nil)
        #expect(saved.destinationAccountID == nil)
        #expect(saved.aiProcessingStatus == .notRequested)
        #expect(saved.reviewStatus == .notRequired)
        #expect(saved.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: draft.date))
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(saved.originalInput.utf8)) as? [String: Any])
        #expect(raw["amountText"] as? String == "5.8")
        #expect(raw["description"] as? String == "  午餐\n")
        #expect(raw["merchantOrLocation"] as? String == "  ")
        #expect(raw["notes"] as? String == "\n")
    }

    @Test func incomeSavesAndCategoriesFollowType() throws {
        let store = try container()
        var draft = expense()
        #expect(draft.categories == TransactionCategory.expenseCategories)
        draft.type = .personalIncome
        #expect(draft.categories == TransactionCategory.incomeCategories)
        draft.category = .partTimeIncome
        draft.amountText = "12.50"
        draft.description = "兼职"
        draft.merchantOrLocation = "  校园  "
        draft.notes = "  本周收入  "
        _ = try ManualTransactionSaver().save(draft, in: store)
        let saved = try #require(try records(in: store).first)
        #expect(saved.type == .personalIncome)
        #expect(saved.category == .partTimeIncome)
        #expect(saved.amountCents == 1250)
        #expect(saved.merchantOrLocation == "校园")
        #expect(saved.notes == "本周收入")
        #expect(saved.sourceAccountID == nil)
        #expect(saved.destinationAccountID == nil)
    }

    @Test func requiredDescriptionAndTypeCategoryCombinationAreValidated() throws {
        let store = try container()
        var draft = expense()
        draft.description = "  \n"
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(draft, in: store) }
        draft.description = "午餐"
        draft.category = .familyTransfer
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(draft, in: store) }
        draft.type = .personalIncome
        draft.category = .meal
        #expect(throws: (any Error).self) { try ManualTransactionSaver().save(draft, in: store) }
        for type in [TransactionType.nonPersonalPayment, .internalTransfer, .balanceAdjustment] {
            draft.type = type
            #expect(throws: (any Error).self) { try ManualTransactionSaver().save(draft, in: store) }
        }
        #expect(try records(in: store).isEmpty)
    }

    @Test func repeatedSaveForOneFormCreatesOnlyOneRecord() throws {
        let store = try container()
        let saver = ManualTransactionSaver()
        let draft = expense()
        let id = try #require(try saver.save(draft, in: store))
        for _ in 0..<20 {
            #expect(try saver.save(draft, in: store) == nil)
        }
        #expect(saver.savedID == id)
        #expect(!saver.isSaving)
        #expect(try records(in: store).count == 1)
    }

    @Test func failedSaveRollsBackAndAllowsOneSuccessfulRetry() throws {
        enum SimulatedFailure: Error { case unavailable }
        let store = try container()
        var attempts = 0
        let saver = ManualTransactionSaver { context in
            attempts += 1
            if attempts == 1 { throw SimulatedFailure.unavailable }
            try context.save()
        }
        let draft = expense()
        #expect(throws: (any Error).self) { try saver.save(draft, in: store) }
        #expect(saver.savedID == nil)
        #expect(!saver.isSaving)
        #expect(try records(in: store).isEmpty)
        let id = try #require(try saver.save(draft, in: store))
        #expect(try saver.save(draft, in: store) == nil)
        #expect(attempts == 2)
        let saved = try records(in: store)
        #expect(saved.count == 1)
        #expect(saved.first?.id == id)
        #expect(saved.first?.amountCents == 580)
    }

    @Test func manualExpenseAndIncomeSurviveDiskStoreReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("manual-transactions.store")
        var ids: [UUID] = []
        do {
            let store = try container(at: url)
            let draft = expense()
            ids.append(try #require(try ManualTransactionSaver().save(draft, in: store)))
            var income = draft
            income.type = .personalIncome
            income.category = .familyTransfer
            income.amountText = "12.50"
            income.description = "生活费"
            ids.append(try #require(try ManualTransactionSaver().save(income, in: store)))
        }
        let reopened = try container(at: url)
        let saved = try records(in: reopened)
        #expect(saved.count == 2)
        #expect(Set(saved.map(\.id)) == Set(ids))
        #expect(saved.first { $0.type == .personalExpense }?.amountCents == 580)
        #expect(saved.first { $0.type == .personalIncome }?.amountCents == 1250)
    }
}
