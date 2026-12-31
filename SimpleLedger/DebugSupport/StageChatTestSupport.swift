#if DEBUG
import Foundation
import SwiftData

/// "STAGE_CHAT_OLD_NOTES": that many already posted notes, one every 6 hours
/// before now, only in the isolated UI-test store.
/// "-stage-chat-no-key": the chat behaves as if no API Key were saved.
/// "-stage-chat-no-motion": replies are there at once, for tests about something else.
/// "-stage-chat-slow-motion": replies appear 8 times slower, so a test can tap in between.
enum StageChatTestSupport {
    static var slowdown: Double { ProcessInfo.processInfo.arguments.contains("-stage-chat-slow-motion") ? 8 : 1 }
    static var hasNoMotion: Bool { ProcessInfo.processInfo.arguments.contains("-stage-chat-no-motion") }
    static var hasNoKey: Bool { ProcessInfo.processInfo.arguments.contains("-stage-chat-no-key") }

    @MainActor
    static func seed(in container: ModelContainer) throws {
        guard ProcessInfo.processInfo.arguments.contains("-stage14-account-test"),
              let count = ProcessInfo.processInfo.environment["STAGE_CHAT_OLD_NOTES"].flatMap(Int.init) else { return }
        try seedNotes(count, in: container)
    }

    @MainActor
    static func seedNotes(_ count: Int, in container: ModelContainer) throws {
        let context = ModelContext(container)
        guard try context.fetchCount(FetchDescriptor<RawEntry>()) == 0 else { return }
        context.autosaveEnabled = false
        let entries = (1...max(1, count)).map { number in
            RawEntry(originalText: "旧记录 \(number)",
                     createdAt: Date.now.addingTimeInterval(-Double(count - number + 1) * 6 * 3_600))
        }
        entries.forEach(context.insert)
        try context.save()
        for (index, entry) in entries.enumerated() {
            var draft = ManualTransactionDraft()
            draft.date = LedgerClock.day(of: entry.createdAt)
            draft.category = .meal
            draft.currency = "SGD"
            draft.amountText = Money.formatted(Int64(501 + index))
            draft.description = "午饭 \(index + 1)"
            let record = try draft.makeTransaction(id: UUID(), originalInput: entry.originalText)
            context.insert(record)
            // As if each had been recorded a minute after it was written.
            try RawEntryManualPosting.attach(record, source: RawEntrySourceSnapshot(entry), in: context,
                                             now: entry.createdAt.addingTimeInterval(60))
        }
        try context.save()
    }
}
#endif
