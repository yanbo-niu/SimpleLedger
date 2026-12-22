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
