import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// One test-owned disk store crosses the real application service boundaries.
/// The transport returns fixed JSON: this checks integration, not model accuracy.
@MainActor
struct Stage29IntegrationTests {
    private let day = ISO8601DateFormatter().date(from: "2026-02-28T12:00:00+08:00")!
    private let nextDay = ISO8601DateFormatter().date(from: "2026-03-01T08:00:00+08:00")!
    private let text = """
      补记2026年2月28日：银行卡午餐先记5块8，核对后我承担10新币，实际银行卡扣20新币。
    晚饭人民币支付，明确折合8新币。家里汇生活费500新币到银行卡。
    从银行卡取现50新币放入现金；朋友给我100新币到银行卡，我给他人民币，这不是我的收入。
    现金买饮料2新币。99号是排队号码，并没有另外花9块99。
    请保留这些原始说明，金额要经我检查后才入账。
    """

    private func container(at url: URL) throws -> ModelContainer {
        let schema = Schema([Item.self, RawEntry.self, LedgerTransaction.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    private func rows<T: PersistentModel>(_ type: T.Type, in store: ModelContainer) throws -> [T] {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        var query = FetchDescriptor<T>()
        query.includePendingChanges = false
        return try context.fetch(query)
    }

    private func snapshot(_ sourceID: UUID, in store: ModelContainer) throws -> PendingCandidateSnapshot {
        try #require(try PendingCandidateReader.load(sourceID: sourceID, in: store))
    }

    private func responseRows(bank: UUID, cash: UUID) -> [[String: Any]] {
        func row(_ description: String, _ type: String, _ category: String?, _ actual: String,
                 _ payment: String?, _ changes: [(UUID, String)] = []) -> [String: Any] {
            ["transactionDate": "2026-02-28", "type": type, "category": category.map { $0 as Any } ?? NSNull(),
             "description": description, "actualAmount": actual,
             "amountBasis": payment == "rmb" ? "explicitSGDEquivalent" : "sgd",
             "paymentMethod": payment.map { $0 as Any } ?? NSNull(),
             "movements": changes.map { ["accountID": $0.0.uuidString, "deltaAmount": $0.1] },
             "merchantOrLocation": NSNull(), "notes": NSNull(),
             "sourceExcerpt": text, "ambiguities": []]
        }
        return [
            row("午餐待核对", "personalExpense", "meal", "-5.80", "sgdAccount", [(bank, "-5.80")]),
            row("人民币晚饭", "personalExpense", "meal", "-8.00", "rmb"),
            row("生活费", "personalIncome", "familyTransfer", "500.00", "sgdAccount", [(bank, "500.00")]),
            row("取现", "internalTransfer", nil, "0.00", "sgdAccount", [(bank, "-50.00"), (cash, "50.00")]),
            row("非个人收款", "nonPersonalPayment", nil, "0.00", "sgdAccount", [(bank, "100.00")]),
            row("错误识别的号码", "personalExpense", "otherExpense", "-9.99", nil)
        ]
    }

    private func transport(_ request: URLRequest, candidates: [[String: Any]]) throws -> (Data, URLResponse) {
        let payload = try JSONSerialization.data(withJSONObject: ["candidates": candidates, "ambiguities": []])
        let body: [String: Any] = ["object": "response", "status": "completed", "error": NSNull(),
            "incomplete_details": NSNull(), "output": [["type": "message", "role": "assistant", "status": "completed",
            "content": [["type": "output_text", "text": String(decoding: payload, as: UTF8.self)]]]]]
        return (try JSONSerialization.data(withJSONObject: body),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func assertMoney(_ store: ModelContainer, bank: UUID, cash: UUID,
                             bankBalance: Int64, cashBalance: Int64, expense: Int64,
                             income: Int64, expenseCount: Int) throws {
        let money = try FinancialLedgerReader.load(in: store)
        #expect(money.balances == [bank: bankBalance, cash: cashBalance])
        #expect(money.expenseCents == expense && money.incomeCents == income)
        #expect(money.netCents == income - expense)
        for period in [FinancialSummaryPeriod.day, .month, .year] {
            let summary = try FinancialSummaryReader.load(in: store, period: period, containing: day)
            #expect(summary.expenseCents == expense && summary.incomeCents == income)
            #expect(summary.expenseTransactionCount == expenseCount)
        }
        let custom = try FinancialSummaryReader.load(in: store, startDate: day, endDate: day)
        #expect(custom.expenseCents == expense && custom.incomeCents == income)
        #expect(custom.expenseTransactionCount == expenseCount)
    }

    @Test func longOriginalToReviewedLedgerExportDeletionAndDiskRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("journey.store")
        let bankID = UUID(), cashID = UUID()
        var source: RawEntrySourceSnapshot!
        var finalCandidateIDs: [UUID] = []
        var approval: CandidateApprovalRequest!
        var transactionIDs: [UUID] = []
        var laterID: UUID!
        let key = Stage29KeyStore()
        var requests = 0

        do {
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            writer.insert(SGDAccount(id: bankID, name: "银行卡", type: .bank, initialBalanceCents: 100_000))
            writer.insert(SGDAccount(id: cashID, name: "现金", type: .cash, initialBalanceCents: 2_000))
            try writer.save()
            let parser = AITransactionParser(keyStore: key) { request in
                requests += 1
                return try transport(request, candidates: responseRows(bank: bankID, cash: cashID))
            }
            let recorder = RawEntryRecorder()
            recorder.input = text
            let sourceID = try #require(try recorder.save(in: store))
            source = RawEntrySourceSnapshot(try #require(try rows(RawEntry.self, in: store).first))
            #expect(source.id == sourceID && source.originalText == text)
            #expect(recorder.input.isEmpty && recorder.hasSavedEntry)
            #expect(requests == 0 && key.reads == 0)
            #expect(try rows(PendingCandidateGroup.self, in: store).isEmpty)
            try assertMoney(store, bank: bankID, cash: cashID, bankBalance: 100_000,
                            cashBalance: 2_000, expense: 0, income: 0, expenseCount: 0)

            // 3.0: this journey keeps checking the pre-3.0 candidate path
            // (drafts saved before 3.0 still post by the SGD rules, including
            // 人民币支付 and transfers). A live 3.0 response must carry the
            // currency fields and is covered by Release30ParsingTests.
            _ = parser
            let transcriber = RawEntryTranscriber(parse: { source, accounts, _ in
                requests += 1
                let data = try JSONSerialization.data(withJSONObject: [
                    "candidates": responseRows(bank: bankID, cash: cashID), "ambiguities": [String]()])
                return try ParsingCandidateValidator.decode(data, source: source, accounts: accounts)
            }, modelID: { "gpt-5.4-mini" })
            await transcriber.transcribe(ids: [sourceID], in: store)
            #expect(requests == 1)
            var pending = try snapshot(sourceID, in: store)
            #expect(pending.candidates.count == 6 && !pending.isCompleted && pending.source == source)
            let review = CandidateReviewStore()
            var meal = CandidateEditDraft(candidate: pending.candidates[0])
            meal.description = "午餐个人承担"
            meal.actualAmountText = "-10.00"
            meal.movementDrafts = [ManualMovementDraft(accountID: bankID, amountText: "-20.00")]
            try review.saveCandidate(groupID: pending.id, expectedRevision: pending.revision, draft: meal, in: store)
            pending = try snapshot(sourceID, in: store)
            try review.removeCandidate(groupID: pending.id, expectedRevision: pending.revision,
                                       candidateID: pending.candidates.last!.id, in: store)
            pending = try snapshot(sourceID, in: store)
            var drinks = CandidateEditDraft(source: source)
            drinks.date = day
            drinks.type = .personalExpense
            drinks.category = .drinksAndSnacks
            drinks.description = "遗漏的现金饮料"
            drinks.actualAmountText = "-2.00"
            drinks.paymentMethod = .sgdAccount
            drinks.movementDrafts = [ManualMovementDraft(accountID: cashID, amountText: "-2.00")]
            try review.saveCandidate(groupID: pending.id, expectedRevision: pending.revision, draft: drinks, in: store)
            pending = try snapshot(sourceID, in: store)
            finalCandidateIDs = pending.candidates.map(\.id)
            #expect(pending.candidates.count == 6 && pending.revision == 3)
            // Preparing and discarding a confirmation cannot publish anything.
            _ = try review.prepareApproval(groupID: pending.id, expectedRevision: pending.revision, in: store)
            try assertMoney(store, bank: bankID, cash: cashID, bankBalance: 100_000,
                            cashBalance: 2_000, expense: 0, income: 0, expenseCount: 0)
            #expect(try LedgerCSVExporter.generate(in: store, startDate: day, endDate: day).transactionIDs.isEmpty)
            let report = try DailySpendingReportReader.load(in: store, relativeTo: nextDay)
            if case .unfinished = report.state {} else { Issue.record("未批准候选必须使昨日报告保持未完成。") }
        }

        do {
            let store = try container(at: url)
            let pending = try snapshot(source.id, in: store)
            #expect(pending.source == source && pending.candidates.map(\.id) == finalCandidateIDs)
            #expect(pending.candidates.first?.actualAmountCents == -1_000)
            #expect(try rows(LedgerTransaction.self, in: store).isEmpty)
            let review = CandidateReviewStore()
            approval = try review.prepareApproval(groupID: pending.id, expectedRevision: pending.revision, in: store)
            let result = try review.approve(approval, in: store)
            transactionIDs = result.transactionIDs
            #expect(!result.wasAlreadyCompleted && transactionIDs.count == 6)
            #expect(try review.approve(approval, in: store).wasAlreadyCompleted)
            try assertMoney(store, bank: bankID, cash: cashID, bankBalance: 153_000,
                            cashBalance: 6_800, expense: 2_000, income: 50_000, expenseCount: 3)
            #expect(try DailySpendingReportReader.load(in: store, relativeTo: nextDay).state
                    == .complete(expenseTransactionCount: 3, expenseByCurrency: ["SGD": 2_000]))
            let ledger = try rows(LedgerTransaction.self, in: store)
            #expect(ledger.allSatisfy { $0.sourceRawEntryID == source.id && $0.sourceRawEntryText == text
                && $0.sourceRawEntryCreatedAt == source.createdAt })
            let export = try LedgerCSVExporter.generate(in: store, startDate: day, endDate: day)
            #expect(Set(export.transactionIDs) == Set(transactionIDs))
            let csv = String(decoding: export.data, as: UTF8.self)
            #expect(export.data.starts(with: [0xEF, 0xBB, 0xBF]))
            #expect(csv.contains(",-10.00,\"SGD\",") && csv.contains(",-20.00,"))
            #expect(csv.contains(",-8.00,\"SGD\",\"新加坡\",\"人民币支付\""))
            #expect(csv.contains(",-50.00,") && csv.contains(",50.00,"))
            #expect(!csv.contains(text) && !csv.contains(key.value))
            let rmbID = try #require(ledger.first { $0.paymentMethod == .rmb }?.id)
            let canceled = try LedgerBatchDeletionSession(records: ledger, selectedIDs: [rmbID])
            _ = try canceled.prepareDeletion(in: store)
            canceled.cancel()
            #expect(try rows(LedgerTransaction.self, in: store).count == 6)
            let deletion = try LedgerBatchDeletionSession(records: ledger, selectedIDs: [rmbID])
            let confirmation = try deletion.prepareDeletion(in: store)
            #expect(try deletion.delete(confirmationID: confirmation.id, in: store) == 1)
            try assertMoney(store, bank: bankID, cash: cashID, bankBalance: 153_000,
                            cashBalance: 6_800, expense: 1_200, income: 50_000, expenseCount: 2)

            var later = ManualTransactionDraft()
            later.date = day
            later.description = "导出后新增，必须保留"
            later.amountText = "3.00"
            laterID = try ManualTransactionSaver().save(later, in: store)
            #expect(laterID != nil)
            let deletingExport = ExportDeletionSession(snapshot: export)
            deletingExport.exportCompleted()
            deletingExport.setFileSavedConfirmed(true)
            let exportedConfirmation = try deletingExport.prepareDeletion(in: store)
            #expect(exportedConfirmation.count == 5 && exportedConfirmation.missingCount == 1)
            let removed = try deletingExport.delete(confirmationID: exportedConfirmation.id, in: store)
            #expect(removed == ExportDeletionResult(deletedCount: 5, missingCount: 1))
            #expect(try review.approve(approval, in: store).transactionIDs == transactionIDs)
            #expect(try rows(LedgerTransaction.self, in: store).map(\.id) == [laterID!])
        }

        do {
            let store = try container(at: url)
            let restored = try snapshot(source.id, in: store)
            #expect(restored.isCompleted && restored.postedTransactionIDs == transactionIDs)
            #expect(restored.candidates.map(\.id) == finalCandidateIDs && restored.source == source)
            #expect(try CandidateReviewStore().approve(approval, in: store).wasAlreadyCompleted)
            var unexpectedCalls = 0
            let transcriber = RawEntryTranscriber(parse: { _, _, _ in
                unexpectedCalls += 1
                throw ParsingError.requestFailed
            }, modelID: { "gpt-5.4-mini" })
            await transcriber.transcribe(ids: [source.id], in: store)
            #expect(unexpectedCalls == 0 && requests == 1)
            #expect(try rows(LedgerTransaction.self, in: store).map(\.id) == [laterID!])
            #expect(try rows(RawEntry.self, in: store).first?.linkedTransactionIDs == transactionIDs)
            try assertMoney(store, bank: bankID, cash: cashID, bankBalance: 100_000,
                            cashBalance: 2_000, expense: 300, income: 0, expenseCount: 1)
        }
    }

    @Test func missingAccountAtApprovalPreservesWholeGroupUntilExplicitCandidateCorrection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("missing-account.store")
        let sourceID: UUID
        let original: RawEntrySourceSnapshot
        do {
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            let bank = SGDAccount(name: "后来缺失的账户", type: .bank, initialBalanceCents: 10_000)
            let entry = RawEntry(originalText: "明确补记2026年2月28日：银行卡吃饭5.8新币，另买饮料2新币，未指定账户。", createdAt: day)
            writer.insert(bank)
            writer.insert(entry)
            try writer.save()
            sourceID = entry.id
            original = RawEntrySourceSnapshot(entry)
            let candidate = ParsedTransactionCandidate(id: UUID(), transactionDate: day,
                type: .personalExpense, category: .meal, transactionDescription: "午餐", actualAmountCents: -580,
                amountBasis: .sgd, paymentMethod: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: bank.id, deltaCents: -580)],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: entry.originalText, ambiguities: [])
            let validFirst = ParsedTransactionCandidate(id: UUID(), transactionDate: day,
                type: .personalExpense, category: .drinksAndSnacks, transactionDescription: "另一笔已核对饮料",
                actualAmountCents: -200, amountBasis: .sgd, paymentMethod: nil, movements: [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: entry.originalText, ambiguities: [])
            let transcriber = RawEntryTranscriber(parse: { source, _, _ in
                ParsedCandidateGroup(id: UUID(), source: source, candidates: [validFirst, candidate], ambiguities: [])
            }, modelID: { "gpt-5.4-mini" })
            await transcriber.transcribe(ids: [sourceID], in: store)
            let pending = try snapshot(sourceID, in: store)
            let review = CandidateReviewStore()
            let request = try review.prepareApproval(groupID: pending.id, expectedRevision: pending.revision, in: store)
            // Corruption is injected only into this test-owned store, after confirmation.
            writer.delete(bank)
            try writer.save()
            #expect(throws: FinancialError.invalidMovements) { try review.approve(request, in: store) }
            #expect(try rows(LedgerTransaction.self, in: store).isEmpty)
            let unchanged = try snapshot(sourceID, in: store)
            #expect(unchanged.revision == pending.revision)
            #expect(unchanged.candidates.map(\.id) == pending.candidates.map(\.id))
            #expect(unchanged.candidates[1].actualAmountCents == -580)
            #expect(unchanged.candidates[1].movements == pending.candidates[1].movements)
            #expect(try rows(RawEntry.self, in: store).first?.status == .needsReview)
        }
        do {
            let store = try container(at: url)
            let pending = try snapshot(sourceID, in: store)
            #expect(pending.source == original && !pending.isCompleted)
            var correction = CandidateEditDraft(candidate: pending.candidates[1])
            correction.selectPayment(nil) // User explicitly selects an unassigned account.
            let review = CandidateReviewStore()
            try review.saveCandidate(groupID: pending.id, expectedRevision: pending.revision, draft: correction, in: store)
            let corrected = try snapshot(sourceID, in: store)
            let request = try review.prepareApproval(groupID: corrected.id, expectedRevision: corrected.revision, in: store)
            #expect(try review.approve(request, in: store).transactionIDs.count == 2)
            #expect(try review.approve(request, in: store).wasAlreadyCompleted)
            let money = try FinancialLedgerReader.load(in: store)
            #expect(money.balances.isEmpty && money.expenseCents == 780)
            #expect(try rows(SGDAccount.self, in: store).isEmpty)
            let correctedRows = try rows(LedgerTransaction.self, in: store)
            #expect(correctedRows.count == 2)
            for row in correctedRows {
                #expect(try row.readFinancials().movements.isEmpty)
                #expect(row.sourceRawEntryText == original.originalText)
            }
        }
    }
}

@MainActor
private final class Stage29KeyStore: APIKeyStore {
    let value = UUID().uuidString + UUID().uuidString
    var reads = 0
    func containsKey() throws -> Bool { true }
    func readKey() throws -> String? { reads += 1; return value }
    func saveKey(_ key: String) throws { Issue.record("集成验证不应写入密钥。") }
    func deleteKey() throws { Issue.record("集成验证不应删除密钥。") }
}
