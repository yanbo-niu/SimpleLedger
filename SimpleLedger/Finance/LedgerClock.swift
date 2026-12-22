import Foundation

/// 3.6 (用户 2026-12-22): "今天"、"昨天" and clock times follow the phone's own
/// time zone, also when travelling. A record's date is a calendar day and stays
/// stored as that day's midnight in Singapore (`LedgerTransaction.transactionDate`),
/// so nothing already saved changes and a day never shifts with the phone.
///
/// The bridge is one step: an instant (now, a note's creation time) becomes the
/// date whose Singapore wall clock reads the same as the phone's wall clock.
/// All day arithmetic and formatting then uses the one Singapore calendar.
/// Pass instants through here; never pass a stored record date.
nonisolated enum LedgerClock {
    /// Tests only: pretend the phone is in this zone.
    @TaskLocal static var testZone: TimeZone?

    static var zone: TimeZone { testZone ?? .autoupdatingCurrent }

    /// The phone's wall clock now, readable with the Singapore calendar.
    static var now: Date { wall(.now) }

    static func wall(_ instant: Date) -> Date {
        guard instant.timeIntervalSinceReferenceDate.isFinite else { return instant }
        let singapore = LedgerTransaction.transactionCalendar.timeZone
        return instant.addingTimeInterval(
            TimeInterval(zone.secondsFromGMT(for: instant) - singapore.secondsFromGMT(for: instant)))
    }

    /// The day (its stored form) on which an instant falls on this phone.
    static func day(of instant: Date) -> Date {
        LedgerTransaction.transactionCalendar.startOfDay(for: wall(instant))
    }

    static var today: Date { day(of: .now) }
}
