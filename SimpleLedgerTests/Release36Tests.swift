import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import SimpleLedger

/// 3.6（2026-12-22 用户批准）：“今天／昨天”按手机时间。
@MainActor
struct Release36ClockTests {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let singapore = TimeZone(identifier: "Asia/Singapore")!

    private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func day(_ text: String) -> Date { instant(text + "T00:00:00+08:00") }

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    @Test func aDayFollowsThePhoneAndIsStoredTheSameWay() {
        // 23:30 in Singapore is already the next day in Tokyo and still the same morning in New York.
        let moment = instant("2026-12-22T23:30:00+08:00")
        LedgerClock.$testZone.withValue(singapore) {
            #expect(LedgerClock.wall(moment) == moment)
            #expect(LedgerClock.day(of: moment) == day("2026-12-22"))
        }
        LedgerClock.$testZone.withValue(tokyo) { #expect(LedgerClock.day(of: moment) == day("2026-12-23")) }
        LedgerClock.$testZone.withValue(newYork) {
            #expect(LedgerClock.day(of: moment) == day("2026-12-22"))
            #expect(LedgerClock.day(of: instant("2026-12-22T10:00:00+08:00")) == day("2026-12-21"))
            // Summer time: 23:30 on 1 July in New York.
            #expect(LedgerClock.day(of: instant("2026-07-01T23:30:00-04:00")) == day("2026-07-01"))
        }
    }

    @Test func newRecordsStartOnThePhonesDay() {
        for zone in [tokyo, newYork, singapore] {
            LedgerClock.$testZone.withValue(zone) {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                let phone = calendar.dateComponents([.year, .month, .day], from: .now)
                let stored = LedgerTransaction.transactionCalendar
                    .dateComponents([.year, .month, .day], from: ManualTransactionDraft().date)
                #expect(stored == phone)
                #expect(ExchangeDraft().date == ManualTransactionDraft().date)
            }
        }
    }

    @Test func aSavedRecordKeepsItsDateWhereverThePhoneIs() throws {
        let store = try container()
        let context = ModelContext(store)
        let record = LedgerTransaction(transactionDate: day("2026-12-22"), type: .personalExpense, category: .meal,
                                       transactionDescription: "面", amountCents: 500, originalInput: "")
        context.insert(record)
        try context.save()
        for zone in [tokyo, newYork] {
            LedgerClock.$testZone.withValue(zone) {
                #expect(LedgerPresentation.dateTitle(record.transactionDate).contains("22"))
                #expect(record.transactionDate == day("2026-12-22"))
            }
        }
    }

    @Test func noteTimesAndPromptUseThePhonesClock() throws {
        let moment = instant("2026-12-22T23:30:00+08:00")
        LedgerClock.$testZone.withValue(tokyo) {
            #expect(RawEntryHistoryPresentation.timestampText(moment).hasPrefix("2026-12-23 00:30"))
            #expect(RawEntryHistoryPresentation.friendlyTimeText(moment, now: moment.addingTimeInterval(60)) == "今天 00:30")
            let id = UUID()
            let prompt = OtherAIPrompt.text(notes: [.init(id: id, text: "面 5", createdAt: moment, location: nil)],
                                            allNoteIDs: [id], accounts: [], location: "SG", now: moment)
            #expect(prompt.contains("saved 2026-12-23 00:30"))
        }
    }

    @Test func unfinishedNotesCountOnThePhonesYesterday() throws {
        let store = try container()
        let context = ModelContext(store)
        // 00:30 on the 23rd in Tokyo, 23:30 on the 22nd in Singapore.
        context.insert(RawEntry(originalText: "面 5", createdAt: instant("2026-12-22T23:30:00+08:00")))
        try context.save()
        let on23rd = day("2026-12-23").addingTimeInterval(8 * 3600), on24th = day("2026-12-24").addingTimeInterval(8 * 3600)
        try LedgerClock.$testZone.withValue(tokyo) {
            try #expect(!UnfinishedWorkReader.previousDay(in: store, relativeTo: on23rd).hasUnfinishedWork)
            try #expect(UnfinishedWorkReader.previousDay(in: store, relativeTo: on24th).hasUnfinishedWork)
        }
        try LedgerClock.$testZone.withValue(singapore) {
            try #expect(UnfinishedWorkReader.previousDay(in: store, relativeTo: on23rd).hasUnfinishedWork)
        }
    }

    @Test func theReminderRingsAtTheChosenTimeOnThePhone() throws {
        let year = Calendar(identifier: .gregorian).component(.year, from: .now) + 1
        // Plans hold wall-clock dates: 08:00 on 5 January, wherever the phone is.
        let fire = day("\(year)-01-05").addingTimeInterval(8 * 3600)
        let request = NativeDailyNotificationCenter.request(.init(id: DailyNotificationPlan.dayID(fire), fireDate: fire))
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.timeZone == nil)
        #expect(trigger.dateComponents.hour == 8 && trigger.dateComponents.day == 5)
        #expect(trigger.nextTriggerDate().map(LedgerClock.wall) == fire)
    }
}

/// 3.6：其他 AI 粘贴时，好的行照收，坏的行说明第几行、为什么。
@MainActor
struct Release36PasteTests {
    private func store(_ notes: [String]) throws -> (ModelContainer, [RawEntry]) {
        let store = try StoreUpgrader.openContainer(ModelConfiguration(
            schema: SchemaV3.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let entries = notes.map { RawEntry(originalText: $0) }
        entries.forEach(store.mainContext.insert)
        try store.mainContext.save()
        return (store, entries)
    }

    private func run(_ rows: [String], notes: [RawEntry], in store: ModelContainer) throws -> OtherAIImport.Result {
        let all = notes.map(\.id)
        var csv = "source_id,type,amount,currency,content,note\n" + rows.joined(separator: "\n")
        for (index, note) in notes.enumerated() {
            csv = csv.replacingOccurrences(of: "{\(index)}", with: OtherAINoteID.make(for: note.id, among: all))
        }
        guard case let .done(result) = try OtherAIImport.run(csv, in: store) else {
            throw ParsingError.invalidResponse
        }
        return result
    }

    private func isUntranscribed(_ entry: RawEntry, in store: ModelContainer) throws -> Bool {
        let id = entry.id
        return try ModelContext(store).fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id }))
            .first?.status == .notTranscribed
    }

    @Test func anUnquotedCommaOnlyLeavesOutItsOwnNote() throws {
        let (store, notes) = try store(["奶茶 5.2", "麻辣香锅 9.3", "地铁 1.8"])
        let result = try run(["{0},expense,5.2,SGD,奶茶,", "{1},expense,9.3,SGD,麻辣香锅,微辣,少油",
                              "{2},expense,1.8,SGD,地铁,"], notes: notes, in: store)
        #expect(result.addedRows == 2 && result.transcribedNotes == 2 && result.unreadableNotes == 1)
        #expect(result.problems == [.init(row: 2, note: "麻辣香锅 9.3", reason: .extraCells)])
        #expect(try isUntranscribed(notes[1], in: store))
        #expect(OtherAITranscription.problemReport(result)?.hasPrefix("第 2 行（麻辣香锅 9.3）：") == true)
    }

    @Test func anUnclosedQuoteDoesNotSwallowTheRowsAfterIt() throws {
        let (store, notes) = try store(["奶茶 5.2", "麻辣香锅 9.3", "地铁 1.8"])
        let result = try run(["{0},expense,5.2,SGD,\"奶茶,", "{1},expense,9.3,SGD,\"麻辣\n香锅\",",
                              "{2},expense,1.8,SGD,\"地铁\","], notes: notes, in: store)
        #expect(result.problems == [.init(row: 1, note: "奶茶 5.2", reason: .brokenQuote)])
        #expect(result.addedRows == 2)
        #expect(try isUntranscribed(notes[0], in: store))
    }

    /// Two records in one note: taking the good one alone would lose the other.
    @Test func aNoteWithOneBadRowStaysWhole() throws {
        let (store, notes) = try store(["奶茶 5.2，午饭 8"])
        let result = try run(["{0},expense,5.2,SGD,奶茶,", "{0},expense,8,SGD,午饭,a,b"], notes: notes, in: store)
        #expect(result.addedRows == 0 && result.problems.map(\.row) == [2])
        #expect(try isUntranscribed(notes[0], in: store))
    }

    @Test func extraEmptyCellsAreHarmlessAndCurrenciesNameTheirRow() throws {
        let (store, notes) = try store(["奶茶 5.2", "吃饭 80 港币"])
        let result = try run(["{0},expense,5.2,SGD,奶茶,,,", "{1},expense,80,HKD,吃饭,"], notes: notes, in: store)
        #expect(result.addedRows == 1)
        #expect(result.problems == [.init(row: 2, note: "吃饭 80 港币", reason: .unsupportedCurrency)])
    }
}

/// 3.6：CSV 导入认出已有的记录，可以整批撤销。
@MainActor
struct Release36ImportTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func row(_ day: String, _ content: String, _ amount: String) -> [LedgerCSVColumn: String] {
        [.date: day, .kind: "支出", .category: "正餐", .description: content, .actual: amount, .currency: "SGD"]
    }

    private func file(_ rows: [[LedgerCSVColumn: String]]) -> Data {
        let lines = [LedgerCSVFormat.headers(.chinese)] + rows.map { row in LedgerCSVColumn.allCases.map { row[$0] ?? "" } }
        return Data(lines.map { $0.map { "\"\($0)\"" }.joined(separator: ",") }.joined(separator: "\r\n").utf8)
    }

    private func count(_ store: ModelContainer) throws -> Int {
        try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>())
    }

    @Test func rowsAlreadyThereAreCountedAndSkippedOneForOne() throws {
        let store = try container()
        let coffee = row("2026-03-02", "咖啡", "-1.80")
        try LedgerCSVImporter.commit(file([coffee, coffee]), expectedCount: 2, in: store)
        // Three equal coffees against two recorded: one is new. A different amount or day is new.
        let next = file([coffee, coffee, coffee, row("2026-03-02", "咖啡", "-1.90"), row("2026-03-03", "咖啡", "-1.80")])
        let preview = try LedgerCSVImporter.preview(next, skippingDuplicates: true, in: store)
        #expect(preview.duplicateCount == 2 && preview.rowCount == 3)
        #expect(try LedgerCSVImporter.preview(next, in: store).rowCount == 5)
        try LedgerCSVImporter.commit(next, expectedCount: 3, skippingDuplicates: true, in: store)
        #expect(try count(store) == 5)
    }

    @Test func aRecordMadeInTheAppIsRecognisedInItsOwnExport() throws {
        let store = try container()
        var draft = ManualTransactionDraft()
        draft.amountText = "12.50"
        draft.description = "午饭"
        _ = try #require(try ManualTransactionSaver().save(draft, in: store))
        let exported = try LedgerCSVExporter.generate(in: store, startDate: draft.date, endDate: draft.date).data
        let preview = try LedgerCSVImporter.preview(exported, skippingDuplicates: true, in: store)
        #expect(preview.duplicateCount == 1 && preview.rowCount == 0)
    }

    @Test func undoRemovesOnlyThatImport() throws {
        let store = try container()
        try LedgerCSVImporter.commit(file([row("2026-03-02", "拉面", "-12.00"), row("2026-03-05", "鸡饭", "-5.00")]),
                                     expectedCount: 2, in: store)
        try LedgerCSVImporter.commit(file([row("2026-04-01", "奶茶", "-5.20")]), expectedCount: 1, in: store)
        var own = ManualTransactionDraft()
        own.amountText = "3"
        own.description = "自己记的"
        _ = try #require(try ManualTransactionSaver().save(own, in: store))

        let batches = try LedgerCSVImportBatches.load(in: store)
        #expect(batches.count == 2)
        let march = try #require(batches.first { $0.count == 2 })
        #expect(march.editedCount == 0)
        #expect(march.lastDate.timeIntervalSince(march.firstDate) == 3 * 86400)
        try LedgerCSVImportBatches.undo(march, in: store)
        #expect(try LedgerCSVImportBatches.load(in: store).map(\.count) == [1])
        #expect(try count(store) == 2)
        // The same confirmation cannot run twice.
        #expect(throws: LedgerBatchDeletionError.recordsChanged) { try LedgerCSVImportBatches.undo(march, in: store) }
    }

    @Test func aFailedUndoKeepsEverything() throws {
        struct Broken: Error {}
        let store = try container()
        try LedgerCSVImporter.commit(file([row("2026-03-02", "拉面", "-12.00")]), expectedCount: 1, in: store)
        let batch = try #require(try LedgerCSVImportBatches.load(in: store).first)
        #expect(throws: Broken.self) { try LedgerCSVImportBatches.undo(batch, in: store, persist: { _ in throw Broken() }) }
        #expect(try count(store) == 1)
    }
}

/// 3.6：账本搜索（内容、商家或地点、金额；所有日期）。
@MainActor
struct Release36SearchTests {
    private func record(_ content: String, _ cents: Int64, merchant: String? = nil, day: Int = 0) throws -> LedgerTransaction {
        let record = LedgerTransaction(transactionDate: Date(timeIntervalSince1970: 1_790_000_000 - Double(day) * 86400),
                                       type: .personalExpense, category: .meal, transactionDescription: content,
                                       merchantOrLocation: merchant, amountCents: abs(cents), originalInput: "")
        try record.setFinancials(.init(actualAmountCents: cents, movements: [], paymentMethod: nil), state: .approved)
        return record
    }

    private func find(_ query: String, _ records: [LedgerTransaction]) -> [String] {
        LedgerSearch.find(query, in: records, currencies: [:]).records.map(\.transactionDescription)
    }

    @Test func findsContentMerchantAndAmount() throws {
        let rows = [try record("麻辣香锅", -930, merchant: "Koufu"), try record("奶茶", -1250), try record("Lunch 711", -120_050)]
        #expect(find("香锅", rows) == ["麻辣香锅"])
        #expect(find("koufu", rows) == ["麻辣香锅"])
        #expect(find("LUNCH", rows) == ["Lunch 711"])
        #expect(find("9.3", rows) == ["麻辣香锅"])
        #expect(find("12", rows) == ["奶茶"]) // 12.50, not 1,200.50
        #expect(find("1,200.5", rows) == ["Lunch 711"])
        #expect(find("711", rows) == ["Lunch 711"])
        #expect(find("香锅 9.30", rows) == ["麻辣香锅"])
        #expect(find("香锅 12", rows).isEmpty)
        #expect(find("  ", rows).isEmpty && find(".", rows).isEmpty)
    }

    @Test func findsWhatTheAccountWasCharged() throws {
        let account = UUID()
        let row = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
                                    transactionDescription: "咖喱饭", amountCents: 800, originalInput: "")
        try row.setFinancials(.init(actualAmountCents: -800, movements: [.init(accountID: account, deltaCents: -4133)],
                                    paymentMethod: .sgdAccount, crossCurrencyAccountID: account), state: .approved)
        #expect(LedgerSearch.find("41.33", in: [row], currencies: [account: "CNY"]).total == 1)
    }

    @Test func manyMatchesShowTheNewestAndStayFast() throws {
        let rows = try (0..<8_800).map { try record("午饭 \($0)", -500, day: $0 % 1000) }
        let clock = ContinuousClock()
        var result = LedgerSearch.Result()
        let time = clock.measure { result = LedgerSearch.find("午饭", in: rows, currencies: [:]) }
        print("MEASURE search 8,800 records \(time)")
        #expect(result.total == 8_800 && result.records.count == LedgerSearch.limit)
        #expect(result.records.first?.transactionDescription == "午饭 0")
        #expect(time < .seconds(1))
    }
}

/// 3.6：完整备份和恢复。Real files in a temporary folder, never the app's store.
@MainActor
@Suite(.serialized)
final class Release36BackupTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Release36Backup-\(UUID().uuidString)", isDirectory: true)
    private var store: URL { folder.appendingPathComponent("ledger.store") }
    private var summaries: URL { folder.appendingPathComponent("summaries.json") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open(_ url: URL) throws -> ModelContainer {
        try StoreUpgrader.openContainer(StoreBackupMaker.configuration(url))
    }

    private func inventory(_ url: URL) throws -> StoreInventory {
        try autoreleasepool { try StoreInventory.read(current: open(url), includes30Columns: true) }
    }

    private func add(_ content: String, to container: ModelContainer) throws {
        var draft = ManualTransactionDraft()
        draft.amountText = "5.20"
        draft.description = content
        _ = try #require(try ManualTransactionSaver().save(draft, in: container))
    }

    /// An account in two currencies, records, a note and an imported record; returns the backup.
    private func filledStoreAndBackup() throws -> Data {
        try autoreleasepool {
            let container = try open(store)
            var account = AccountDraft()
            account.name = "DBS"
            try account.setType(.bank)
            account.addLine("CNY")
            for line in account.lines { account.setBalanceText("100", for: line.id) }
            _ = try #require(try AccountSaver().save(account, in: container))
            try add("奶茶", to: container)
            let context = ModelContext(container)
            context.insert(RawEntry(originalText: "麻辣香锅 9.3"))
            let imported = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
                                             transactionDescription: "旧账", amountCents: 100, originalInput: "")
            try imported.setFinancials(.init(actualAmountCents: -100, movements: [], paymentMethod: nil), state: .approved)
            imported.markImported(batch: UUID())
            context.insert(imported)
            try context.save()
            try Data(#"{"A":"理解"}"#.utf8).write(to: summaries)
            return try StoreBackupMaker.make(from: container, summariesURL: summaries)
        }
    }

    @Test func aBackupBringsBackEveryValue() throws {
        let backup = try filledStoreAndBackup()
        let before = try inventory(store)
        let checked = try StoreRestore.check(backup)
        #expect(checked.summary.transactions == 2 && checked.summary.notes == 1 && checked.summary.accounts == 2)
        try autoreleasepool {
            let container = try open(store)
            try add("备份后记的", to: container)
            try StoreRestore.stage(checked, for: container)
            #expect(StoreRestore.isPending(for: container))
        }
        try FileManager.default.removeItem(at: summaries)
        #expect(try inventory(store) != before)
        try StoreRestore.applyPending(to: store, summariesURL: summaries)
        #expect(StoreRestore.lastOutcome == .restored)
        #expect(try inventory(store) == before)
        #expect(CandidateSummaryStore(url: summaries).url == summaries)
        #expect(FileManager.default.fileExists(atPath: summaries.path))
        // Once only: records added after the restore stay.
        try autoreleasepool { try add("恢复后记的", to: open(store)) }
        let later = try inventory(store)
        try StoreRestore.applyPending(to: store, summariesURL: summaries)
        #expect(try inventory(store) == later)
        StoreRestore.lastOutcome = nil
    }

    @Test func aFailedCheckAfterReplacingPutsTheOldRecordsBack() throws {
        let checked = try StoreRestore.check(filledStoreAndBackup())
        try autoreleasepool {
            let container = try open(store)
            try add("备份后记的", to: container)
            try StoreRestore.stage(checked, for: container)
        }
        let before = try inventory(store)
        try StoreRestore.applyPending(to: store, summariesURL: summaries) { $0.counts["LedgerTransaction"] = 99 }
        #expect(StoreRestore.lastOutcome == .failed)
        #expect(try inventory(store) == before)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(StoreRestore.folderName).path))
        StoreRestore.lastOutcome = nil
    }

    /// Killed after the old files were removed: the next launch finishes, and
    /// the copy made first is still the old records.
    @Test func anInterruptedRestoreFinishesAtTheNextLaunch() throws {
        let checked = try StoreRestore.check(filledStoreAndBackup())
        let wanted = try inventory(store)
        try autoreleasepool {
            let container = try open(store)
            try add("备份后记的", to: container)
            try StoreRestore.stage(checked, for: container)
        }
        let old = try inventory(store)
        let snapshot = try StoreSnapshot.take(of: store, label: "before-restore")
        let pending = folder.appendingPathComponent(StoreRestore.folderName)
        try Data(snapshot.folder.lastPathComponent.utf8).write(to: pending.appendingPathComponent("previous.txt"))
        for (_, url) in StoreSnapshot.files(of: store) { try? FileManager.default.removeItem(at: url) }
        let staged = try Data(contentsOf: pending.appendingPathComponent("backup.json"))

        try StoreRestore.applyPending(to: store, summariesURL: summaries)
        #expect(StoreRestore.lastOutcome == .restored)
        #expect(try inventory(store) == wanted)

        // The same interruption, but the backup turns out unusable: old records return.
        for (_, url) in StoreSnapshot.files(of: store) { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        try staged.write(to: pending.appendingPathComponent("backup.json"))
        try Data(snapshot.folder.lastPathComponent.utf8).write(to: pending.appendingPathComponent("previous.txt"))
        try StoreRestore.applyPending(to: store, summariesURL: summaries) { $0.counts = [:] }
        #expect(StoreRestore.lastOutcome == .failed)
        #expect(try inventory(store) == old)
        StoreRestore.lastOutcome = nil
    }

    /// Killed halfway, and the backup cannot be read any more: the old records
    /// return. If their copy cannot be read either, nothing is opened or dropped.
    @Test func anInterruptedRestoreWithADamagedBackupPutsTheOldRecordsBack() throws {
        let checked = try StoreRestore.check(filledStoreAndBackup())
        try autoreleasepool {
            let container = try open(store)
            try add("备份后记的", to: container)
            try StoreRestore.stage(checked, for: container)
        }
        let old = try inventory(store)
        let snapshot = try StoreSnapshot.take(of: store, label: "before-restore")
        let pending = folder.appendingPathComponent(StoreRestore.folderName)
        try Data(snapshot.folder.lastPathComponent.utf8).write(to: pending.appendingPathComponent("previous.txt"))
        for (_, url) in StoreSnapshot.files(of: store) { try? FileManager.default.removeItem(at: url) }
        try Data("broken".utf8).write(to: pending.appendingPathComponent("backup.json"))

        let away = folder.appendingPathComponent("away")
        try FileManager.default.moveItem(at: snapshot.folder, to: away)
        #expect(throws: (any Error).self) { try StoreRestore.applyPending(to: self.store, summariesURL: self.summaries) }
        #expect(FileManager.default.fileExists(atPath: pending.appendingPathComponent("previous.txt").path))
        try FileManager.default.moveItem(at: away, to: snapshot.folder)

        try StoreRestore.applyPending(to: store, summariesURL: summaries)
        #expect(StoreRestore.lastOutcome == .failed)
        #expect(try inventory(store) == old)
        StoreRestore.lastOutcome = nil
    }

    @Test func aNewPhoneWithoutRecordsCanRestore() throws {
        let backup = try filledStoreAndBackup()
        let wanted = try inventory(store)
        let checked = try StoreRestore.check(backup)
        try autoreleasepool { try StoreRestore.stage(checked, for: open(store)) }
        for (_, url) in StoreSnapshot.files(of: store) { try? FileManager.default.removeItem(at: url) }
        try StoreRestore.applyPending(to: store, summariesURL: summaries)
        #expect(StoreRestore.lastOutcome == .restored)
        #expect(try inventory(store) == wanted)
        StoreRestore.lastOutcome = nil
    }

    @Test func wrongDamagedAndNewerFilesAreRefused() throws {
        let backup = try filledStoreAndBackup()
        #expect(throws: StoreBackupError.notABackup) { try StoreRestore.check(Data("日期,类型".utf8)) }
        #expect(throws: StoreBackupError.notABackup) { try StoreRestore.check(Data(#"{"a":1}"#.utf8)) }
        var json = try #require(try JSONSerialization.jsonObject(with: backup) as? [String: Any])
        json["version"] = 2
        let newer = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: StoreBackupError.newerVersion) { try StoreRestore.check(newer) }
        json["version"] = 1
        json["store"] = Data("broken".utf8).base64EncodedString()
        let damaged = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: StoreBackupError.damaged) { try StoreRestore.check(damaged) }
        #expect(throws: StoreBackupError.self) { try StoreRestore.check(backup.prefix(backup.count / 2)) }
    }

    @Test func theFileNeverHoldsAKey() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: filledStoreAndBackup()) as? [String: Any])
        #expect(Set(json.keys).isSubset(of: ["format", "version", "createdAt", "appVersion", "store", "storeSHA256",
                                             "summaries", "location", "remembersPaymentHabits", "lastBalanceSync"]))
    }
}
