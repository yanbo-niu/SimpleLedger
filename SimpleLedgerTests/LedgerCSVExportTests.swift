import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// CSV is decoded independently from the exporter before checking persisted
/// financial values. All stores, records and approval workflows are test-owned.
@MainActor
struct LedgerCSVExportTests {
    private enum CSVError: Error { case malformed }
    private let day = ISO8601DateFormatter().date(from: "2026-11-04T12:00:00+08:00")!
    /// The pre-3.0 17 columns. 3.0 adds columns (checked in
    /// LedgerCSVFormatTests); `decode` checks the full 3.0 header and then
    /// projects every row onto these, so the assertions below keep their indexes.
    private let headers = [
        "日期", "类型", "资金往来用途", "分类", "内容", "实际个人收支", "币种", "支付方式",
        "账户1", "账户1变化", "账户2", "账户2变化",
        "商家/地点", "备注", "结清状态", "记录时间", "最后修改时间"
    ]

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func writer(_ store: ModelContainer) -> ModelContext {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return context
    }

    private func transaction(_ actual: Int64 = -580, on date: Date? = nil,
                             description: String = "中文午餐", payment: PaymentMethod? = nil,
                             movements: [AccountMovement] = [], type: TransactionType? = nil,
                             id: UUID = UUID(), createdAt: Date? = nil) throws -> LedgerTransaction {
        let kind = type ?? (actual < 0 ? .personalExpense : actual > 0 ? .personalIncome : .nonPersonalPayment)
        let category: TransactionCategory? = actual < 0 ? .meal : actual > 0 ? .otherIncome : nil
        let record = LedgerTransaction(id: id, transactionDate: date ?? day, type: kind,
            category: category, transactionDescription: description, amountCents: 580,
            originalInput: "不应导出的原始表单配置标记", createdAt: createdAt ?? day)
        try record.setFinancials(.init(actualAmountCents: actual, movements: movements,
                                     paymentMethod: payment), state: .approved)
        return record
    }

    private func generate(_ store: ModelContainer, from start: Date? = nil,
                          through end: Date? = nil) throws -> LedgerCSVSnapshot {
        try LedgerCSVExporter.generate(in: store, startDate: start ?? day, endDate: end ?? day)
    }

    // Byte-level reader: UTF-8 payloads are opaque while ASCII commas, CRLF,
    // quoting and doubled quotes determine field/record boundaries. In-field
    // CR, LF and CRLF bytes are preserved exactly.
    private func decode(_ data: Data) throws -> [[String]] {
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        let bytes = Array(data.dropFirst(3))
        var records: [[String]] = [], record: [String] = [], field: [UInt8] = []
        var quoted = false, closedQuote = false, position = 0
        func finishField() throws {
            guard let value = String(bytes: field, encoding: .utf8) else { throw CSVError.malformed }
            record.append(value)
            field = []
            closedQuote = false
        }
        while position < bytes.count {
            let byte = bytes[position]
            if quoted {
                if byte == 34 {
                    if position + 1 < bytes.count && bytes[position + 1] == 34 {
                        field.append(34)
                        position += 1
                    } else {
                        quoted = false
                        closedQuote = true
                    }
                } else { field.append(byte) }
            } else {
                switch byte {
                case 34:
                    guard field.isEmpty && !closedQuote else { throw CSVError.malformed }
                    quoted = true
                case 44:
                    try finishField()
                case 13:
                    guard position + 1 < bytes.count, bytes[position + 1] == 10 else { throw CSVError.malformed }
                    try finishField()
                    records.append(record)
                    record = []
                    position += 1
                case 10:
                    throw CSVError.malformed
                default:
                    guard !closedQuote else { throw CSVError.malformed }
                    field.append(byte)
                }
            }
            position += 1
        }
        guard !quoted, field.isEmpty, record.isEmpty else { throw CSVError.malformed }
        #expect(records.first == LedgerCSVFormat.headers)
        #expect(records.allSatisfy { $0.count == LedgerCSVFormat.headers.count })
        let positions = headers.map { LedgerCSVFormat.headers.firstIndex(of: $0)! }
        return records.map { record in positions.map { $0 < record.count ? record[$0] : "" } }
    }

    private func rows(_ snapshot: LedgerCSVSnapshot) throws -> [String: [String]] {
        let decoded = try decode(snapshot.data)
        // v2.5 removed the ID column: rows follow the snapshot's exported ID order.
        #expect(decoded.count == snapshot.transactionIDs.count + 1)
        return Dictionary(uniqueKeysWithValues: zip(snapshot.transactionIDs.map(\.uuidString), decoded.dropFirst()))
    }

    @Test func chineseUTF8AndApprovedMetadataAreComplete() throws {
        let store = try container(), context = writer(store)
        let created = date("2026-11-04T08:10:11+08:00").addingTimeInterval(0.125)
        let modified = created.addingTimeInterval(60.5)
        let record = try transaction(description: "今天中午吃蛋包饭 🍚", payment: .rmb, createdAt: created)
        record.merchantOrLocation = "食堂一楼"
        record.notes = "人民币已付，SGD 等值由本人提供"
        record.reviewStatus = .approved
        record.settlementStatus = .settled
        record.modifiedAt = modified
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: "来源全文不自动导出", createdAt: created)
        record.preserveRawEntrySource(source)
        context.insert(record)
        try context.save()
        let export = try generate(store)
        let row = try #require(try rows(export)[record.id.uuidString])
        #expect(export.transactionIDs == [record.id])
        #expect(export.excludedTransactionIDs.isEmpty)
        #expect(row[0...7] == ["2026-11-04", "支出", "", "正餐", "今天中午吃蛋包饭 🍚", "-5.80", "SGD", "人民币支付"])
        #expect(Array(row[8...11]) == Array(repeating: "", count: 4))
        #expect(row[12...16] == ["食堂一楼", "人民币已付，SGD 等值由本人提供", "已结清",
                                 "2026-11-04 08:10", "2026-11-04 08:11"])
        #expect(!row.contains(source.id.uuidString))
        #expect(!row.contains(record.id.uuidString))
        #expect(export.protectedTextCellCount == 0)
        #expect(export.filename.hasSuffix(".csv"))
        #expect(export.filename.contains("2026-11-04"))
    }

    @Test func longDescriptionRetainsEveryUTF8ByteAndOneLogicalRow() throws {
        let store = try container(), context = writer(store)
        let text = (0..<500).map { "第\($0)段：午餐、交通和学习费用；保留长描述 🍜" }.joined(separator: "\n")
        let record = try transaction(description: text)
        context.insert(record)
        try context.save()
        let export = try generate(store)
        let decoded = try decode(export.data)
        #expect(decoded.count == 2)
        #expect(decoded[1][4].utf8.elementsEqual(text.utf8))
        #expect(export.transactionIDs.count == 1)
    }

    @Test func commasQuotesCRLFAndStandaloneLineBreaksRoundTripAcrossTextFields() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "银行卡,\"一号\"\r\n联名账户", type: .bank)
        let record = try transaction(description: "他说\"午饭,加蛋\"\r\n第二行\n第三行\r第四行",
            payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -580)])
        record.merchantOrLocation = "店铺,\"A\"\n二楼"
        record.notes = "备注: \"已付\",\r\n保留 CRLF、LF\n与 CR\r结束"
        context.insert(bank)
        context.insert(record)
        try context.save()
        let export = try generate(store)
        let decoded = try decode(export.data)
        #expect(decoded.count == 2)
        #expect(decoded[1][4] == record.transactionDescription)
        #expect(decoded[1][7] == bank.name)
        #expect(decoded[1][8] == bank.name)
        #expect(decoded[1][12] == record.merchantOrLocation)
        #expect(decoded[1][13] == record.notes)
        let wire = try #require(String(data: export.data, encoding: .utf8))
        #expect(wire.contains("\"\"午饭,加蛋\"\""))
        #expect(wire.hasSuffix("\r\n"))
    }

    @Test func negativePositiveAndZeroActualValuesRemainNumeric() throws {
        let store = try container(), context = writer(store)
        let expected: [(Int64, String)] = [(-1, "-0.01"), (-580, "-5.80"), (0, "0.00"), (1, "0.01"), (12_345, "123.45")]
        let transactions = try expected.map { try transaction($0.0) }
        transactions.forEach { context.insert($0) }
        try context.save()
        let export = try generate(store)
        let result = try rows(export)
        for (record, expectation) in zip(transactions, expected) {
            let row = try #require(result[record.id.uuidString])
            #expect(row[5] == expectation.1)
            #expect(try Money.parseSigned(row[5]) == expectation.0)
            #expect(!row[5].contains("S$"))
            #expect(!row[5].contains("SGD"))
            #expect(!row[5].hasPrefix("文本："))
        }
    }

    @Test func int64ExtremesAndBeyondDoublePrecisionAreExactWithoutAggregation() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: Int64.max)
        context.insert(bank)
        let expected: [(Int64, String)] = [
            (Int64.max, "92233720368547758.07"), (Int64.min, "-92233720368547758.08"),
            (9_007_199_254_740_993, "90071992547409.93")
        ]
        let transactions = try expected.map {
            try transaction($0.0, payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: $0.0)])
        }
        transactions.forEach { context.insert($0) }
        try context.save()
        let result = try rows(generate(store))
        for (record, expectation) in zip(transactions, expected) {
            let row = try #require(result[record.id.uuidString])
            #expect(row[5] == expectation.1)
            #expect(row[9] == expectation.1)
        }
        #expect(bank.initialBalanceCents == Int64.max)
    }

    @Test func twoAccountTransferIsOneRowAndKeepsIndependentSignedMovements() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "同名账户", type: .bank)
        let cash = SGDAccount(name: "同名账户", type: .cash)
        let transfer = try transaction(0, description: "银行卡取现", payment: .sgdAccount,
            movements: [.init(accountID: bank.id, deltaCents: -5000), .init(accountID: cash.id, deltaCents: 5000)],
            type: .internalTransfer)
        context.insert(bank)
        context.insert(cash)
        context.insert(transfer)
        try context.save()
        let export = try generate(store)
        let decoded = try decode(export.data)
        #expect(decoded.count == 2)
        #expect(export.transactionIDs == [transfer.id])
        #expect(decoded[1][1...11] == ["资金往来", "兑换／转账", "", "银行卡取现", "0.00", "SGD",
            "兑换／转账", "同名账户", "-50.00", "同名账户", "50.00"])
    }

    @Test func partialPersonalExpenseNonPersonalFlowsRMBAndUnspecifiedRemainDistinct() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "主要银行", type: .bank)
        let partial = try transaction(-1000, payment: .sgdAccount,
            movements: [.init(accountID: bank.id, deltaCents: -2000)])
        let receipt = try transaction(0, payment: .sgdAccount,
            movements: [.init(accountID: bank.id, deltaCents: 10_000)])
        let advance = try transaction(0, payment: .sgdAccount,
            movements: [.init(accountID: bank.id, deltaCents: -1200)])
        let rmb = try transaction(-800, payment: .rmb)
        let unassigned = try transaction(-200)
        let channelUnknown = try transaction(-300, movements: [.init(accountID: bank.id, deltaCents: -300)])
        context.insert(bank)
        [partial, receipt, advance, rmb, unassigned, channelUnknown].forEach { context.insert($0) }
        try context.save()
        let result = try rows(generate(store))
        #expect(result[partial.id.uuidString]?[5] == "-10.00")
        #expect(result[partial.id.uuidString]?[9] == "-20.00")
        #expect(result[receipt.id.uuidString]?[5] == "0.00")
        #expect(result[receipt.id.uuidString]?[9] == "100.00")
        #expect(result[advance.id.uuidString]?[5] == "0.00")
        #expect(result[advance.id.uuidString]?[9] == "-12.00")
        #expect(result[rmb.id.uuidString]?[7] == "人民币支付")
        #expect(result[unassigned.id.uuidString]?[7] == "未指定账户")
        #expect(result[channelUnknown.id.uuidString]?[7] == "支付方式未指定")
        #expect(result[rmb.id.uuidString]?[9] == "")
        #expect(result[unassigned.id.uuidString]?[9] == "")
    }

    @Test func emptyDateRangeExportsOnlyHeadersWithoutInventedZeroTransaction() throws {
        let store = try container(), context = writer(store)
        context.insert(try transaction(on: date("2026-11-03T23:59:59+08:00")))
        context.insert(RawEntry(originalText: "未转录原文不能出现在空 CSV", createdAt: day))
        try context.save()
        let export = try generate(store)
        #expect(try decode(export.data) == [headers])
        #expect(export.transactionIDs.isEmpty)
        #expect(export.excludedTransactionIDs.isEmpty)
        #expect(export.protectedTextCellCount == 0)
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }

    @Test func inclusiveSameSingaporeDayUsesMidnightBoundariesIndependentOfInputClockTimes() throws {
        let store = try container(), context = writer(store)
        let preceding = try transaction(on: date("2026-11-03T15:59:59Z"))
        let first = try transaction(on: date("2026-11-03T16:00:00Z"))
        let last = try transaction(on: date("2026-11-04T15:59:59Z"))
        let following = try transaction(on: date("2026-11-04T16:00:00Z"))
        [preceding, first, last, following].forEach { context.insert($0) }
        try context.save()
        let export = try generate(store, from: date("2026-11-04T23:59:59+08:00"),
                                  through: date("2026-11-04T00:00:00+08:00"))
        #expect(Set(export.transactionIDs) == [first.id, last.id])
        #expect(export.interval.start == date("2026-11-03T16:00:00Z"))
        #expect(export.interval.end == date("2026-11-04T16:00:00Z"))
        #expect(try decode(export.data).dropFirst().allSatisfy { $0[0] == "2026-11-04" })
        let equivalent = try generate(store, from: date("2026-11-03T08:00:00-08:00"),
                                      through: date("2026-11-04T07:59:59-08:00"))
        #expect(equivalent.data == export.data)
    }

    @Test func inclusiveRangesCrossYearAndLeapDayWithoutLeakingNextDay() throws {
        let store = try container(), context = writer(store)
        let days = ["2023-12-30", "2023-12-31", "2024-01-01", "2024-01-02",
                    "2024-02-28", "2024-02-29", "2024-03-01", "2024-03-02"]
        let transactions = try days.map { try transaction(on: date("\($0)T12:00:00+08:00")) }
        transactions.forEach { context.insert($0) }
        try context.save()
        let newYear = try generate(store, from: date("2023-12-31T12:00:00+08:00"),
                                   through: date("2024-01-01T12:00:00+08:00"))
        #expect(newYear.transactionIDs == [transactions[1].id, transactions[2].id])
        let leap = try generate(store, from: date("2024-02-28T12:00:00+08:00"),
                                through: date("2024-03-01T12:00:00+08:00"))
        #expect(leap.transactionIDs == Array(transactions[4...6]).map(\.id))
        #expect(try decode(leap.data).dropFirst().map { $0[0] } == ["2024-02-28", "2024-02-29", "2024-03-01"])
    }

    @Test func reversedAndNonFiniteDateRangesAreRejected() throws {
        let store = try container()
        #expect(throws: (any Error).self) {
            try generate(store, from: day, through: date("2026-11-03T23:59:59+08:00"))
        }
        for invalid in [Date(timeIntervalSinceReferenceDate: .infinity), Date(timeIntervalSinceReferenceDate: .nan)] {
            #expect(throws: (any Error).self) { try generate(store, from: invalid) }
            #expect(throws: (any Error).self) { try generate(store, through: invalid) }
        }
    }

    @Test func excludesAllUnapprovedFormalStatesAndLegacySuccessWithoutFinancialApproval() throws {
        let store = try container(), context = writer(store)
        let approved = try transaction()
        context.insert(approved)
        let states: [(AIProcessingStatus, ReviewStatus, FinancialState)] = [
            (.notRequested, .notRequired, .needsReview), (.succeeded, .approved, .needsReview),
            (.notRequested, .needsReview, .approved), (.notRequested, .rejected, .approved),
            (.pending, .approved, .approved), (.processing, .approved, .approved), (.failed, .approved, .approved)
        ]
        var excluded: Set<UUID> = []
        for (ai, review, financial) in states {
            let record = try transaction(-99999, description: "不应进入导出的未批准记录")
            record.aiProcessingStatus = ai
            record.reviewStatus = review
            try record.setFinancials(.init(actualAmountCents: -99999, movements: []), state: financial)
            context.insert(record)
            excluded.insert(record.id)
        }
        let legacy = LedgerTransaction(transactionDate: day, type: .personalExpense, category: .meal,
            transactionDescription: "旧 succeeded 不等于批准", amountCents: 12345, originalInput: "旧资料",
            aiProcessingStatus: .succeeded, reviewStatus: .approved)
        context.insert(legacy)
        excluded.insert(legacy.id)
        for status in RawEntryStatus.allCases {
            context.insert(RawEntry(originalText: "原文\(status.rawValue)不得导出", createdAt: day, status: status))
        }
        try context.save()
        let export = try generate(store)
        #expect(export.transactionIDs == [approved.id])
        #expect(export.excludedTransactionIDs == excluded)
        #expect(try decode(export.data).count == 2)
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 9)
        #expect(legacy.financialVersion == nil)
    }

    @Test func actualCandidatesAppearOnlyAfterExplicitApprovalAndDeletedFormalRowsStayDeleted() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "候选银行", type: .bank, initialBalanceCents: 10_000)
        let source = RawEntry(originalText: "午饭自己承担 10 元，银行扣 20 元。人民币饮料折合 2 元。",
                              createdAt: day, status: .needsReview)
        let candidates = [
            ParsedTransactionCandidate(id: UUID(), transactionDate: LedgerTransaction.transactionCalendar.startOfDay(for: day), type: .personalExpense, category: .meal,
                transactionDescription: "个人部分承担", actualAmountCents: -1000, amountBasis: .sgd,
                paymentMethod: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -2000)],
                merchantOrLocation: "食堂", notes: "另付朋友部分", sourceExcerpt: source.originalText, ambiguities: []),
            ParsedTransactionCandidate(id: UUID(), transactionDate: LedgerTransaction.transactionCalendar.startOfDay(for: day), type: .personalExpense, category: .drinksAndSnacks,
                transactionDescription: "人民币饮料", actualAmountCents: -200, amountBasis: .explicitSGDEquivalent,
                paymentMethod: .rmb, movements: [], merchantOrLocation: nil, notes: nil,
                sourceExcerpt: source.originalText, ambiguities: [])
        ]
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(bank)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (position, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                sourceRawEntryID: source.id, position: position))
        }
        try context.save()
        #expect(try generate(store).transactionIDs.isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 10_000)
        let review = CandidateReviewStore()
        let request = try review.prepareApproval(groupID: parsed.id, expectedRevision: 0, in: store)
        #expect(try generate(store).transactionIDs.isEmpty)
        let approval = try review.approve(request, in: store)
        let export = try generate(store)
        #expect(Set(export.transactionIDs) == Set(approval.transactionIDs))
        let values = try rows(export)
        #expect(values[approval.transactionIDs[0].uuidString]?[5] == "-10.00")
        #expect(values[approval.transactionIDs[0].uuidString]?[9] == "-20.00")
        #expect(values[approval.transactionIDs[1].uuidString]?[7] == "人民币支付")
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 8000)
        #expect(try TransactionEditor().delete(id: approval.transactionIDs[0], in: store))
        #expect(try review.approve(request, in: store).wasAlreadyCompleted)
        let afterDeletion = try generate(store)
        #expect(afterDeletion.transactionIDs == [approval.transactionIDs[1]])
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 10_000)
        #expect(try context.fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 2)
    }

    @Test func emptyApprovedCandidateGroupDoesNotProduceFinancialCSVRow() throws {
        let store = try container(), context = writer(store)
        let source = RawEntry(originalText: "今天没有记账事项", createdAt: day, status: .needsReview)
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source), candidates: [], ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        try context.save()
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: parsed.id, expectedRevision: 0, in: store)
        #expect(try service.approve(request, in: store).transactionIDs.isEmpty)
        #expect(try decode(generate(store).data) == [headers])
    }

    @Test func ignoresOtherContextsUnsavedInsertEditDeleteAndAccountRename() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "已保存银行", type: .bank)
        let first = try transaction(payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -580)])
        let second = try transaction(-200)
        context.insert(bank)
        context.insert(first)
        context.insert(second)
        try context.save()
        let original = try generate(store)
        bank.name = "未保存银行名称"
        first.transactionDescription = "未保存修改"
        try first.setFinancials(.init(actualAmountCents: -9900, movements: []), state: .approved)
        context.delete(second)
        context.insert(try transaction(-7700))
        for _ in 0..<3 { #expect(try generate(store).data == original.data) }
        #expect(context.hasChanges)
        context.rollback()
        #expect(try generate(store).data == original.data)
    }

    @Test func exportSnapshotStaysFixedWhileNewExportsReadCommittedEditsAndNewRecords() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "导出时账户名称", type: .bank)
        let record = try transaction(payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -580)])
        context.insert(bank)
        context.insert(record)
        try context.save()
        let snapshot = try generate(store)
        let bytes = snapshot.data
        bank.name = "后来改名"
        record.transactionDescription = "后来修改"
        try record.setFinancials(.init(actualAmountCents: -800,
            movements: [.init(accountID: bank.id, deltaCents: -900)], paymentMethod: .sgdAccount), state: .approved)
        let added = try transaction(1200)
        context.insert(added)
        try context.save()
        let later = try generate(store)
        #expect(snapshot.data == bytes)
        #expect(snapshot.transactionIDs == [record.id])
        #expect(Set(later.transactionIDs) == [record.id, added.id])
        let current = try #require(try rows(later)[record.id.uuidString])
        #expect(current[4] == "后来修改")
        #expect(current[5] == "-8.00")
        #expect(current[8] == "后来改名")
        #expect(current[9] == "-9.00")
    }

    @Test func stableOrderingUsesDateCreationTimeAndUUIDAndSurvivesDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("csv.store")
        let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let c = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let d = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let previous = date("2026-11-03T12:00:00+08:00")
        let snapshot = try autoreleasepool {
            let store = try container(at: url), context = writer(store)
            context.insert(try transaction(id: b, createdAt: day))
            context.insert(try transaction(id: a, createdAt: day))
            context.insert(try transaction(id: d, createdAt: day.addingTimeInterval(-1)))
            context.insert(try transaction(on: previous, id: c, createdAt: day.addingTimeInterval(100)))
            try context.save()
            return try generate(store, from: previous)
        }
        #expect(snapshot.transactionIDs == [c, d, a, b])
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                let current = try generate(reopened, from: previous)
                #expect(current.transactionIDs == [c, d, a, b])
                #expect(current.data == snapshot.data)
            }
        }
    }

    @Test func invalidApprovedAccountReferenceFailsWholeExportButUnrelatedDateDoesNot() throws {
        let store = try container(), context = writer(store)
        let valid = try transaction()
        let otherDay = date("2026-11-05T00:00:00+08:00")
        let invalid = try transaction(on: otherDay, payment: .sgdAccount,
            movements: [.init(accountID: UUID(), deltaCents: -580)])
        context.insert(valid)
        context.insert(invalid)
        try context.save()
        #expect(try generate(store).transactionIDs == [valid.id])
        #expect(throws: (any Error).self) { try generate(store, through: otherDay) }
        #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
        #expect(invalid.actualAmountCents == -580)
    }

    @Test func dangerousTextPrefixesArePreservedBehindVisibleSafeTextMarker() throws {
        let samples = ["=1+1", "+SUM(A1)", "-1+2", "@SUM(A1)", "＝1+1", "＋1", "－1", "＠函数()",
            "  =1", "\t=1", "\r=1", "\n普通文字", "\u{200B}=1", "\u{FEFF}@SUM(A1)", "  \t+1",
            "'=1+1", "''=1+1", "  '+SUM(A1)", "'0012"]
        let store = try container(), context = writer(store)
        let transactions = try samples.map { try transaction(description: $0) }
        transactions.forEach { context.insert($0) }
        try context.save()
        let committed = Dictionary(uniqueKeysWithValues:
            try writer(store).fetch(LedgerTransaction.ledgerFetchDescriptor).map { ($0.id, $0.transactionDescription) })
        let export = try generate(store), result = try rows(export)
        for (transaction, original) in zip(transactions, samples) {
            let stored = try #require(committed[transaction.id])
            if original.hasPrefix("\u{FEFF}") {
                // The current SwiftData string bridge removes a leading BOM
                // before a fresh committed read. Export must match that saved
                // value; the pure encoder's BOM preservation is tested below.
                #expect(stored == "@SUM(A1)")
            } else {
                #expect(stored.utf8.elementsEqual(original.utf8))
            }
            let exported = try #require(result[transaction.id.uuidString]?[4])
            #expect(exported.utf8.elementsEqual(("文本：" + stored).utf8))
        }
        #expect(export.protectedTextCellCount == samples.count)
    }

    @Test func protectsEveryUserTextColumnWhileNumericFinancialCellsStayNumeric() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "=HYPERLINK(\"https://example.invalid\",\"x\")", type: .bank)
        let cash = SGDAccount(name: "+SUM(1,2)", type: .cash)
        let record = try transaction(-580, description: "@命令", payment: .sgdAccount,
            movements: [.init(accountID: bank.id, deltaCents: -700), .init(accountID: cash.id, deltaCents: 120)])
        record.merchantOrLocation = "\t-1+1"
        record.notes = "  ＝1+1"
        context.insert(bank)
        context.insert(cash)
        context.insert(record)
        try context.save()
        let export = try generate(store), row = try #require(try rows(export)[record.id.uuidString])
        #expect(row[4] == "文本：@命令")
        #expect(row[8] == "文本：" + bank.name)
        #expect(row[10] == "文本：" + cash.name)
        #expect(row[12] == "文本：\t-1+1")
        #expect(row[13] == "文本：  ＝1+1")
        #expect(row[5] == "-5.80")
        #expect(row[9] == "-7.00")
        #expect(row[11] == "1.20")
        #expect(export.protectedTextCellCount == 5)
    }

    @Test func numericLookingUserTextPreservesLeadingZerosLongDigitsAndDateLikeValues() throws {
        let samples = ["001234", "123456789012345678901234567890", "2026-11-04", ".005", "  0012", "1e20"]
        let store = try container(), context = writer(store)
        let transactions = try samples.map { try transaction(description: $0) }
        transactions.forEach { context.insert($0) }
        try context.save()
        let export = try generate(store), result = try rows(export)
        for (transaction, original) in zip(transactions, samples) {
            #expect(result[transaction.id.uuidString]?[4] == "文本：" + original)
            #expect(result[transaction.id.uuidString]?[5] == "-5.80")
        }
        #expect(export.protectedTextCellCount == samples.count)
    }

    @Test func quotesAndSeparatorsCannotBreakOutIntoFormulaCellsOrExtraRows() throws {
        let store = try container(), context = writer(store)
        let text = "普通文字\",=1+1,\"\r\n=SUM(A1)\n\";@命令"
        let record = try transaction(description: text)
        record.notes = "'原始单引号保留"
        context.insert(record)
        try context.save()
        let export = try generate(store), decoded = try decode(export.data)
        #expect(decoded.count == 2)
        #expect(decoded[1].count == 17)
        #expect(decoded[1][4] == text)
        #expect(decoded[1][13] == "文本：'原始单引号保留")
        #expect(export.protectedTextCellCount == 1)
    }

    @Test func unsupportedControlsRejectExportWithoutSilentlyDroppingTextOrChangingLedger() throws {
        for control in ["\u{0B}", "\u{0C}", "\u{1B}", "\u{7F}"] {
            let store = try container(), context = writer(store)
            let record = try transaction(description: "前文" + control + "后文")
            context.insert(record)
            try context.save()
            #expect(throws: LedgerCSVExportError.unsupportedControlCharacter) { try generate(store) }
            let saved = try #require(try writer(store).fetch(LedgerTransaction.ledgerFetchDescriptor).first)
            #expect(saved.transactionDescription == "前文" + control + "后文")
            #expect(saved.id == record.id)
            #expect(saved.actualAmountCents == -580)
        }
    }

    @Test func encoderPreservesLeadingBOMAndRejectsNULWhileExportMatchesCommittedStorage() throws {
        var protectedCount = 0
        let original = "\u{FEFF}@SUM(A1)"
        let encoded = try LedgerCSVExporter.userText(original, protectedCount: &protectedCount)
        #expect(encoded.utf8.elementsEqual(("\"文本：" + original + "\"").utf8))
        #expect(protectedCount == 1)
        #expect(throws: LedgerCSVExportError.unsupportedControlCharacter) {
            try LedgerCSVExporter.userText("前文\u{0}后文", protectedCount: &protectedCount)
        }
        #expect(protectedCount == 1)

        // Existing SwiftData persistence currently exposes the prefix before
        // NUL on a fresh read. This happened before CSV generation: do not
        // mistake the in-memory pre-save string for approved committed data.
        let store = try container(), context = writer(store)
        let record = try transaction(description: "前文\u{0}后文")
        context.insert(record)
        try context.save()
        let beforeExport = try #require(try writer(store).fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        #expect(beforeExport.transactionDescription == "前文")
        let export = try generate(store)
        let row = try #require(try rows(export)[record.id.uuidString])
        #expect(row[4] == beforeExport.transactionDescription)
        let afterExport = try #require(try writer(store).fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        #expect(afterExport.transactionDescription == beforeExport.transactionDescription)
        #expect(afterExport.id == record.id)
        #expect(afterExport.actualAmountCents == -580)
    }

    @Test func exportsOnlyWhitelistedLedgerMetadataAndNeverConfigurationOrRawSourceText() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "可以导出的名称", type: .bank, aliases: ["不导出的账户别名"],
                              initialBalanceCents: 123_456_789)
        let record = try transaction(payment: .sgdAccount, movements: [.init(accountID: bank.id, deltaCents: -580)])
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: "不导出的私密原文快照", createdAt: day)
        record.preserveRawEntrySource(source)
        context.insert(bank)
        context.insert(record)
        context.insert(RawEntry(originalText: "未选择原文不导出", createdAt: day))
        try context.save()
        let export = try generate(store)
        let csv = try #require(String(data: export.data, encoding: .utf8))
        for forbidden in ["不导出的账户别名", "不导出的私密原文快照", "未选择原文不导出",
                          "不应导出的原始表单配置标记", "1234567.89", "API Key", "Authorization", "模型"] {
            #expect(!csv.contains(forbidden))
        }
        #expect(try decode(export.data).first == headers)
        // v2.5: no internal IDs or enum codes in the readable CSV.
        for code in [source.id.uuidString, bank.id.uuidString, record.id.uuidString,
                     "personalExpense", "sgdAccount", "meal"] {
            #expect(!csv.contains(code))
        }
        #expect(bank.initialBalanceCents == 123_456_789)
        #expect(try context.fetchCount(FetchDescriptor<RawEntry>()) == 1)
    }
}
