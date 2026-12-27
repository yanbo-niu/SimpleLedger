import Foundation

/// 3.10: settings and day marks of the transport reminder. Kept as one JSON
/// value in UserDefaults; no SwiftData change. New fields must stay optional or
/// decode with a default, so an older value can still be read.
struct TransportReminderState: Codable, Equatable {
    var isEnabled = false
    var hour = 22
    var minute = 0
    /// Account (group) ID of the default account.
    var accountID: UUID?
    /// The day the reminder was last turned on; earlier days are never asked about.
    var startDay: String?
    /// 今天没坐车.
    var skippedDays: Set<String> = []
    /// What was typed in a reply that could not be saved, by day.
    var unsavedReplies: [String: String] = [:]
    /// Replies already dealt with, newest last.
    var handledReplies: [String] = []

    func fireDate(on day: Date) -> Date {
        LedgerTransaction.transactionCalendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }
}

struct TransportReminderStore {
    /// Stored on devices; never rename.
    static let key = "transportReminder.state"
    let defaults: UserDefaults

    init(defaults: UserDefaults = Self.defaultStore) { self.defaults = defaults }

    func load() -> TransportReminderState {
        guard let data = defaults.data(forKey: Self.key),
              let state = try? JSONDecoder().decode(TransportReminderState.self, from: data),
              (0...23).contains(state.hour), (0...59).contains(state.minute) else { return TransportReminderState() }
        return state
    }

    func save(_ state: TransportReminderState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static var defaultStore: UserDefaults {
        #if DEBUG
        // Tests and UI-test launches never touch the user's real setting.
        if Stage15TestIsolation.isTestLaunch,
           let defaults = UserDefaults(suiteName: "TransportReminder.Tests.\(testProcessID)") {
            return defaults
        }
        #endif
        return .standard
    }

    #if DEBUG
    private static let testProcessID = UUID().uuidString
    #endif
}
