import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryHistoryTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test func everyPersistedStatusRemainsVisibleWithStableNewestFirstOrder() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let statuses: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]
        let labels = ["未转录", "处理中", "待复核", "已转录", "转录失败"]
        let ids = (1...5).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        // Reverse insertion order so equal timestamps cannot rely on fetch order.
        for index in statuses.indices.reversed() {
            context.insert(RawEntry(
                id: ids[index], originalText: "原文 \(index)",
                createdAt: index == 4 ? created.addingTimeInterval(1) : created,
                status: statuses[index]
            ))
        }
        try context.save()
        let loaded = try RawEntryHistoryReader.load(in: store)
        let untranscribed = RawEntryHistoryPresentation.records(loaded, filter: .untranscribed)
        let transcribed = RawEntryHistoryPresentation.records(loaded, filter: .pending)
        #expect(RawEntryHistoryPresentation.records(loaded, filter: .approved).isEmpty)
        #expect(loaded.filter { $0.status == .succeeded || $0.status == .needsReview }.allSatisfy { !$0.canTranscribe })
        #expect(untranscribed.map(\.id) == [ids[4], ids[0], ids[1]])
        #expect(transcribed.map(\.id) == [ids[2], ids[3]])
        #expect(Set((untranscribed + transcribed).map(\.id)) == Set(ids))
        #expect(Set(untranscribed.map(\.id)).isDisjoint(with: Set(transcribed.map(\.id))))
        for index in statuses.indices {
            #expect(RawEntryHistoryPresentation.statusText(statuses[index]) == labels[index])
        }
    }

    @Test func timestampsUseSingaporeCalendarAcrossMidnightAndKeepMilliseconds() throws {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let beforeMidnight = try #require(parser.date(from: "2026-11-01T15:59:59.125Z"))
        let midnight = try #require(parser.date(from: "2026-11-01T16:00:00.250Z"))
        let equivalent = try #require(parser.date(from: "2026-11-01T08:00:00.250-08:00"))
        #expect(RawEntryHistoryPresentation.timestampText(beforeMidnight) == "2026-11-01 23:59:59.125")
        #expect(RawEntryHistoryPresentation.timestampText(midnight) == "2026-11-02 00:00:00.250")
        #expect(RawEntryHistoryPresentation.timestampText(equivalent) == "2026-11-02 00:00:00.250")
    }

    @Test func homeSavedLongTextRefreshesWithoutPublishingOrSavingUncommittedData() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let transaction = LedgerTransaction(
            transactionDate: .now, type: .personalExpense, category: .meal,
            transactionDescription: "既有正式账目", amountCents: 580, originalInput: "旧交易原文"
        )
        context.insert(transaction)
        try context.save()
        let transactionID = transaction.id
        let modifiedAt = transaction.modifiedAt
        let text = "  今天中午吃蛋包饭花了5块8\n" + String(repeating: "多行中文原文 🥤 不裁剪\n", count: 200) + "  "
        let recorder = RawEntryRecorder()
        recorder.input = text
        let id = try #require(try recorder.save(in: store))
        let initial = try RawEntryHistoryReader.load(in: store)
        let first = try #require(initial.first)
        #expect(first.id == id)
        #expect(first.originalText == text)
        #expect(first.status == .notTranscribed)
        let created = first.createdAt

        let pending = RawEntry(originalText: "尚未提交，不应出现在历史")
        context.insert(pending)
        for _ in 0..<3 {
            let loaded = try RawEntryHistoryReader.load(in: store)
            #expect(RawEntryHistoryPresentation.records(loaded, filter: .untranscribed).map(\.id) == [id])
            #expect(RawEntryHistoryPresentation.records(loaded, filter: .pending).isEmpty)
            #expect(context.hasChanges)
        }
        recorder.input = "第二次从首页保存"
        let nextID = try #require(try recorder.save(in: store))
        #expect(Set(try RawEntryHistoryReader.load(in: store).map(\.id)) == Set([id, nextID]))
        let reader = ModelContext(store)
        let originals = try reader.fetch(FetchDescriptor<RawEntry>())
        let unchanged = try #require(originals.first { $0.id == id })
        #expect(originals.count == 2)
        #expect(unchanged.originalText == text)
        #expect(unchanged.createdAt == created)
        #expect(unchanged.updatedAt == created)
        #expect(unchanged.status == .notTranscribed)
        #expect(unchanged.linkedTransactionIDs.isEmpty)
        #expect(unchanged.errorMessage == nil)
        let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
        #expect(transactions.count == 1)
        #expect(transactions.first?.id == transactionID)
        #expect(transactions.first?.amountCents == 580)
        #expect(transactions.first?.modifiedAt == modifiedAt)
        #expect(transactions.first?.originalInput == "旧交易原文")
        context.rollback()
    }

    @Test func reopeningHistoryPreservesAllStatusesAndMetadataOnDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.store")
        let statuses: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]
        let ids = statuses.map { _ in UUID() }
        let linkedIDs = [UUID(), UUID()]
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let updated = created.addingTimeInterval(60.5)
        try autoreleasepool {
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            for index in statuses.indices {
                writer.insert(RawEntry(
                    id: ids[index], originalText: "  原文 \(index)\n保留空白  ", createdAt: created,
                    status: statuses[index], linkedTransactionIDs: linkedIDs,
                    errorMessage: "保留的状态信息", updatedAt: updated
                ))
            }
            try writer.save()
            for filter in [RawEntryHistoryFilter.untranscribed, .pending, .untranscribed] {
                _ = RawEntryHistoryPresentation.records(try RawEntryHistoryReader.load(in: store), filter: filter)
            }
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            let history = try RawEntryHistoryReader.load(in: reopened)
            #expect(history.count == 5)
            #expect(RawEntryHistoryPresentation.records(history, filter: .pending).count == 5)
            #expect(RawEntryHistoryPresentation.records(history, filter: .untranscribed).isEmpty)
            let reader = ModelContext(reopened)
            let stored = try reader.fetch(FetchDescriptor<RawEntry>())
            #expect(stored.count == 5)
            for index in statuses.indices {
                let entry = try #require(stored.first { $0.id == ids[index] })
                let row = try #require(history.first { $0.id == ids[index] })
                #expect(row.originalText == "  原文 \(index)\n保留空白  ")
                #expect(row.createdAt == created)
                #expect(row.status == statuses[index])
                #expect(entry.status == statuses[index])
                #expect(entry.updatedAt == updated)
                #expect(entry.linkedTransactionIDs == linkedIDs)
                #expect(entry.errorMessage == "保留的状态信息")
            }
            #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        }
    }
}
