import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct SimpleLedgerTests {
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

    private func date(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }

    @Test func accountlessExpenseKeepsSafeDefaultsAndSingaporeDate() throws {
        let store = try container()
        let context = ModelContext(store)
        let input = "  今天中午吃蛋包饭花了5块8\n"
        let transaction = LedgerTransaction(
            transactionDate: try date("2026-10-31T15:59:59Z"),
            type: .personalExpense, category: .meal,
            transactionDescription: "午餐", amountCents: 580, originalInput: input
        )
        #expect(transaction.transactionDate == (try date("2026-10-30T16:00:00Z")))
        transaction.transactionDate = try date("2026-10-31T23:30:00Z")
        #expect(transaction.transactionDate == (try date("2026-10-31T16:00:00Z")))
        context.insert(transaction)
        try context.save()
        let saved = try #require(ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(saved.id == transaction.id)
        #expect(saved.amountCents == 580)
        #expect(saved.type == .personalExpense)
        #expect(saved.sourceAccountID == nil)
        #expect(saved.destinationAccountID == nil)
        #expect(saved.merchantOrLocation == nil)
        #expect(saved.notes == nil)
        #expect(saved.settlementStatus == nil)
        #expect(saved.aiProcessingStatus == .notRequested)
        #expect(saved.reviewStatus == .notRequired)
        #expect(saved.originalInput == input)
        #expect(saved.createdAt == saved.modifiedAt)
        #expect(saved.transactionDate == (try date("2026-10-31T16:00:00Z")))
    }

    @Test func transactionIDRemainsUniqueInPersistence() throws {
        let store = try container()
        let id = UUID()
        for _ in 0..<2 {
            let context = ModelContext(store)
            context.insert(LedgerTransaction(
                id: id, transactionDate: try date("2026-11-01T00:00:00Z"),
                type: .personalExpense, transactionDescription: "午餐",
                amountCents: 580, originalInput: "午餐5块8"
            ))
            try context.save()
        }
        let saved = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
        #expect(saved.count == 1)
        #expect(saved.first?.id == id)
    }

    @Test func diskStoreReopensWithAllFieldsAndExactLargeAmount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("transactions.store")
        let id = UUID()
        let source = UUID()
        let destination = UUID()
        let created = try date("2026-10-31T18:10:11Z")
        let modified = try date("2026-10-31T19:20:21Z")
        let exactCents: Int64 = 9_007_199_254_740_993
        let input = "  替朋友付了午餐，等待报销。\n保留原文  "
        do {
            let store = try container(at: url)
            let context = ModelContext(store)
            context.insert(LedgerTransaction(
                id: id, transactionDate: modified, type: .nonPersonalPayment, category: .meal,
                transactionDescription: "代付午餐", merchantOrLocation: "食阁",
                amountCents: exactCents, sourceAccountID: source, destinationAccountID: destination,
                notes: "等待朋友结算", originalInput: input, aiProcessingStatus: .succeeded,
                reviewStatus: .approved, settlementStatus: .partiallySettled,
                createdAt: created, modifiedAt: modified
            ))
            try context.save()
        }
        let reopened = try container(at: url)
        let saved = try #require(ModelContext(reopened).fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(saved.id == id)
        #expect(saved.transactionDate == (try date("2026-10-31T16:00:00Z")))
        #expect(saved.type == .nonPersonalPayment)
        #expect(saved.category == .meal)
        #expect(saved.transactionDescription == "代付午餐")
        #expect(saved.merchantOrLocation == "食阁")
        #expect(saved.amountCents == exactCents)
        #expect(saved.sourceAccountID == source)
        #expect(saved.destinationAccountID == destination)
        #expect(saved.notes == "等待朋友结算")
        #expect(saved.originalInput == input)
        #expect(saved.aiProcessingStatus == .succeeded)
        #expect(saved.reviewStatus == .approved)
        #expect(saved.settlementStatus == .partiallySettled)
        #expect(saved.createdAt == created)
        #expect(saved.modifiedAt == modified)
    }

    @Test func transactionTypesCategoriesAndStatusesSurvivePersistence() throws {
        let store = try container()
        let context = ModelContext(store)
        let types = TransactionType.allCases
        let categories = TransactionCategory.allCases
        let aiStatuses = AIProcessingStatus.allCases
        let reviewStatuses = ReviewStatus.allCases
        let settlements: [SettlementStatus?] = [nil] + SettlementStatus.allCases.map { Optional($0) }
        var ids: [UUID] = []
        for index in categories.indices {
            let type = types[index % types.count]
            let transaction = LedgerTransaction(
                transactionDate: try date("2026-11-01T00:00:00Z"), type: type,
                category: categories[index], transactionDescription: "测试 \(index)",
                amountCents: type == .balanceAdjustment ? -580 : 580,
                originalInput: "原始输入 \(index)",
                aiProcessingStatus: aiStatuses[index % aiStatuses.count],
                reviewStatus: reviewStatuses[index % reviewStatuses.count],
                settlementStatus: settlements[index % settlements.count]
            )
            ids.append(transaction.id)
            context.insert(transaction)
        }
        let transfer = LedgerTransaction(
            transactionDate: try date("2026-11-01T00:00:00Z"), type: .internalTransfer,
            transactionDescription: "账户间转账", amountCents: 100,
            sourceAccountID: UUID(), destinationAccountID: UUID(), originalInput: "转100分"
        )
        context.insert(transfer)
        try context.save()
        let saved = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
        #expect(saved.count == categories.count + 1)
        #expect(Set(ids).count == ids.count)
        for (index, id) in ids.enumerated() {
            let transaction = try #require(saved.first { $0.id == id })
            let expectedType = types[index % types.count]
            #expect(transaction.type == expectedType)
            #expect(transaction.category == categories[index])
            #expect(transaction.amountCents == (expectedType == .balanceAdjustment ? -580 : 580))
            #expect(transaction.aiProcessingStatus == aiStatuses[index % aiStatuses.count])
            #expect(transaction.reviewStatus == reviewStatuses[index % reviewStatuses.count])
            #expect(transaction.settlementStatus == settlements[index % settlements.count])
        }
        let savedTransfer = try #require(saved.first { $0.id == transfer.id })
        #expect(savedTransfer.category == nil)
        #expect(savedTransfer.sourceAccountID == transfer.sourceAccountID)
        #expect(savedTransfer.destinationAccountID == transfer.destinationAccountID)
        #expect(savedTransfer.type == .internalTransfer)
    }

    @Test func predefinedCategoriesMatchTheApprovedChineseLists() {
        #expect(TransactionCategory.expenseCategories.map(\.displayName) == [
            "正餐", "饮料零食", "食材", "交通", "订阅服务", "学习费用", "日常购物", "娱乐", "医疗健康", "其他"
        ])
        #expect(TransactionCategory.incomeCategories.map(\.displayName) == [
            "家庭转账", "兼职收入", "奖学金/补助", "押金退款", "银行卡返现", "其他退款", "其他收入"
        ])
        #expect(Set(TransactionCategory.expenseCategories).isDisjoint(with: TransactionCategory.incomeCategories))
        #expect(TransactionCategory.allCases.count == 17) // v2.5: +3 income categories
        #expect(TransactionType.allCases.count == 5)
    }
}
