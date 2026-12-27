import Foundation

/// One evening reminder, for exactly one calendar day. The day travels in the
/// notification itself, so a reply after midnight or in another time zone still
/// belongs to the day that was asked about.
struct TransportReminderRequest: Equatable {
    let day: String
    let fireDate: Date
    let title: String
    let body: String
    var id: String { TransportReminderPlan.prefix + day }
}

/// iOS cannot decide anything at the moment a notification fires, so the next
/// 14 days are scheduled one by one and corrected on every refresh.
@MainActor
enum TransportReminderPlan {
    nonisolated static let prefix = "simpleledger.transport."
    nonisolated static let followUpPrefix = "simpleledger.transportfollowup."
    /// With the daily reminder's horizon this stays below iOS's 64 pending notifications.
    static let horizon = 14

    static func make(_ state: TransportReminderState, recorded: Set<String>, accountText: String?,
                     permitted: Bool, now: Date) -> [TransportReminderRequest] {
        guard state.isEnabled, permitted, let accountText else { return [] }
        let today = LedgerTransaction.transactionCalendar.startOfDay(for: now)
        return (0..<horizon).compactMap { offset in
            let day = TransportFareDays.offset(offset, from: today)
            let key = TransportFareDays.key(day)
            let fire = state.fireDate(on: day)
            guard fire > now, !recorded.contains(key), !state.skippedDays.contains(key) else { return nil }
            return TransportReminderRequest(day: key, fireDate: fire,
                title: String(localized: "今天交通费一共多少？"), body: accountText)
        }
    }
}
