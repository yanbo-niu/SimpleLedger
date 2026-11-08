import Foundation

/// Fixed 7-day balance sync cycle anchored on the most recent sync moment.
/// Pure date arithmetic; Asia/Singapore has no daylight saving, so a week is
/// always 7 × 24 hours.
enum BalanceSyncSchedule {
    static let period: TimeInterval = 7 * 24 * 60 * 60

    static func nextAutoSync(after lastSync: Date) -> Date {
        lastSync.addingTimeInterval(period)
    }

    /// Returns the sync time that should be in effect at `now`.
    /// - No stored time (first launch after upgrade): `now` becomes the first sync.
    /// - Due (now ≥ last + 7 days): advance to the latest elapsed 7-day node, so
    ///   the cycle stays fixed even after several weeks without opening the app.
    /// - Otherwise the stored time is kept unchanged.
    static func resolve(lastSync: Date?, now: Date) -> Date {
        guard let lastSync else { return now }
        let elapsed = now.timeIntervalSince(lastSync)
        guard elapsed >= period else { return lastSync }
        let periods = (elapsed / period).rounded(.down)
        return lastSync.addingTimeInterval(periods * period)
    }

    static var calendar: Calendar {
        LedgerTransaction.transactionCalendar
    }

    /// "11月8日" in Asia/Singapore.
    static func dayText(_ date: Date) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }
}

/// The only persisted sync value is one timestamp in UserDefaults. Syncing
/// never touches SwiftData records.
struct BalanceSyncStore {
    static let key = "accountBalanceLastSyncAt"
    let defaults: UserDefaults

    init(defaults: UserDefaults = Self.defaultStore) {
        self.defaults = defaults
    }

    var lastSync: Date? {
        guard defaults.object(forKey: Self.key) != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: Self.key))
    }

    /// Initializes or auto-advances the stored time, returning the effective value.
    @discardableResult
    func refresh(now: Date = .now) -> Date {
        let current = lastSync
        let resolved = BalanceSyncSchedule.resolve(lastSync: current, now: now)
        if resolved != current { save(resolved) }
        return resolved
    }

    /// Manual sync: the current moment becomes the new sync time for all accounts.
    @discardableResult
    func syncNow(_ now: Date = .now) -> Date {
        save(now)
        return now
    }

    private func save(_ date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.key)
    }

    static var defaultStore: UserDefaults {
        #if DEBUG
        // Tests and UI-test launches never touch the user's real sync time.
        let process = ProcessInfo.processInfo
        if Stage15TestIsolation.isUnitTestHost || process.arguments.contains(where: { $0.hasPrefix("-stage") }),
           let defaults = UserDefaults(suiteName: "BalanceSync.Tests.\(testProcessID)") {
            return defaults
        }
        #endif
        return .standard
    }

    #if DEBUG
    private static let testProcessID = UUID().uuidString
    #endif
}

enum BalanceChangeDirection: Equatable {
    case decreased, increased, unchanged
}

struct BalanceSyncSummary: Equatable {
    let syncedTotalCents: Int64
    let currentTotalCents: Int64
    let changeCents: Int64

    var direction: BalanceChangeDirection {
        changeCents < 0 ? .decreased : (changeCents > 0 ? .increased : .unchanged)
    }

    /// "比上次同步少了 S$45.20" / "多了 S$68.00" / "与上次同步持平".
    var changeText: String {
        var magnitude = SGDAmount.formatted(changeCents)
        if magnitude.hasPrefix("-") { magnitude.removeFirst() }
        let amount = "S$\(magnitude)"
        switch direction {
        case .decreased: return "比上次同步少了 \(amount)"
        case .increased: return "比上次同步多了 \(amount)"
        case .unchanged: return "与上次同步持平"
        }
    }

    /// Overflow-checked integer totals; throws instead of showing a wrong number.
    static func make(synced: [Int64], current: [Int64]) throws -> BalanceSyncSummary {
        let syncedTotal = try FinancialEngine.checkedSum(synced)
        let currentTotal = try FinancialEngine.checkedSum(current)
        let (change, overflow) = currentTotal.subtractingReportingOverflow(syncedTotal)
        guard !overflow else { throw FinancialError.overflow }
        return BalanceSyncSummary(syncedTotalCents: syncedTotal, currentTotalCents: currentTotal, changeCents: change)
    }
}
