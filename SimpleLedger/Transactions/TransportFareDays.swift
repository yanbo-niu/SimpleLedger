import Foundation
import SwiftData

/// 3.10: which days still have no transport fare. A day counts as recorded once
/// it has any saved personal expense in the transport category; raw notes and
/// unconfirmed candidates do not count. Days are the stored calendar days
/// (`LedgerClock.day`), written as "2026-12-26".
@MainActor
enum TransportFareDays {
    static let lookBackDays = 3

    static func key(_ day: Date) -> String {
        let c = LedgerTransaction.transactionCalendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func day(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let day = LedgerTransaction.transactionCalendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        return day.flatMap { Self.key($0) == key ? $0 : nil }
    }

    static func offset(_ days: Int, from day: Date) -> Date {
        LedgerTransaction.transactionCalendar.date(byAdding: .day, value: days, to: day)!
    }

    /// Read fresh every time, so a deleted or moved record counts again at once.
    static func recorded(from day: Date, in container: ModelContainer) throws -> Set<String> {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return Set(try context.fetch(LedgerTransaction.fetchDescriptor(from: day))
            .filter { $0.type == .personalExpense && $0.category == .transport }
            .map { key($0.transactionDate) })
    }

    /// Oldest first: the last three days, then today once the reminder time has
    /// passed. Never before the day the feature was turned on. `now` is the
    /// phone's wall clock (`LedgerClock.now`).
    static func missing(_ state: TransportReminderState, recorded: Set<String>, now: Date) -> [Date] {
        guard state.isEnabled, let start = state.startDay else { return [] }
        let today = LedgerTransaction.transactionCalendar.startOfDay(for: now)
        return (-lookBackDays...0).map { offset($0, from: today) }.filter { day in
            let key = key(day)
            return key >= start && !recorded.contains(key) && !state.skippedDays.contains(key)
                && (day < today || state.fireDate(on: day) <= now)
        }
    }
}
