import Foundation

struct DailyNotificationSettings: Codable, Equatable {
    var isEnabled = false
    var hour = 8
    var minute = 0
    var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }
}

struct DailyNotificationReservation: Codable, Equatable {
    let id: String
    let fireDate: Date
}

struct DailyNotificationState: Codable, Equatable {
    var version = 1
    var settings = DailyNotificationSettings()
    /// Days at or below this fence must never be scheduled again, even if the
    /// device clock moves backwards or the user clears delivered notifications.
    var blockedThrough: Date?
    var reservations: [DailyNotificationReservation] = []

    var isValid: Bool {
        guard version == 1, settings.isValid, reservations.count <= DailyNotificationPlan.maxReservations,
              Set(reservations.map(\.id)).count == reservations.count else { return false }
        func supported(_ date: Date) -> Bool {
            let calendar = LedgerTransaction.transactionCalendar
            let start = calendar.date(from: DateComponents(year: 2, month: 1, day: 1))!
            let end = calendar.date(from: DateComponents(year: 9999, month: 1, day: 1))!
            return date.timeIntervalSinceReferenceDate.isFinite && date >= start && date < end
        }
        if let blockedThrough {
            guard supported(blockedThrough),
                  LedgerTransaction.transactionCalendar.startOfDay(for: blockedThrough) == blockedThrough else { return false }
        }
        return reservations.allSatisfy { value in
            supported(value.fireDate) && value.id == DailyNotificationPlan.dayID(value.fireDate)
        }
    }
}

struct DailyNotificationPending: Equatable {
    let id: String
    let fireDate: Date?
    /// The identifier/trigger shape is correct. Content is compared separately,
    /// so a request with outdated text is replaced instead of blocking its day.
    let isCurrentGenericRequest: Bool
    var content: DailyNotificationContent? = nil
}

/// Title and body of one daily notification, built for the day before it fires.
struct DailyNotificationContent: Equatable {
    let title: String
    let body: String
    static let generic = DailyNotificationContent(title: DailyNotificationPlan.title,
                                                  body: DailyNotificationPlan.body)
}

struct DailyNotificationPlan {
    static let prefix = "simpleledger.daily."
    /// 3.10: 45 (60 before), so that with the transport reminders the app stays
    /// below the 64 pending notifications iOS keeps.
    static let horizon = 45
    /// Saved states hold up to the largest horizon ever used, plus today.
    static let maxReservations = 61
    static let title = String(localized: "昨日支出")
    /// Fallback used only when yesterday's records cannot be read.
    static let body = String(localized: "打开简记，查看昨天的收支和待处理记录。")
    let state: DailyNotificationState
    let requests: [DailyNotificationReservation]
    let removeIDs: [String]

    static func dayID(_ date: Date) -> String {
        let c = LedgerTransaction.transactionCalendar.dateComponents([.year, .month, .day], from: date)
        return prefix + String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func make(state original: DailyNotificationState, settings: DailyNotificationSettings,
                     permitted: Bool, pending: [DailyNotificationPending], deliveredIDs: Set<String>,
                     now: Date) throws -> DailyNotificationPlan {
        let calendar = LedgerTransaction.transactionCalendar
        let firstDay = calendar.date(from: DateComponents(year: 2, month: 1, day: 1))!
        let lastDay = calendar.date(from: DateComponents(year: 9998, month: 1, day: 1))!
        guard settings.isValid, now.timeIntervalSinceReferenceDate.isFinite,
              now >= firstDay, now < lastDay,
              original.isValid else { throw DailyNotificationError.invalidState }
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        var state = original
        state.settings = settings
        state.blockedThrough = max(original.blockedThrough ?? yesterday, yesterday)
        func block(_ date: Date) {
            state.blockedThrough = max(state.blockedThrough!, calendar.startOfDay(for: date))
        }
        let owned = pending.filter { $0.id.hasPrefix(prefix) }
        let todayID = dayID(today)
        let todayReservation = original.reservations.first { $0.id == todayID }
        // A changed configuration never reuses an already reserved current day.
        // This also avoids the race between cancelling and the old trigger firing.
        if original.settings != settings, todayReservation != nil { block(today) }
        for reservation in original.reservations where reservation.fireDate <= now {
            block(reservation.fireDate)
        }
        if let reserved = todayReservation,
           !owned.contains(where: { $0.id == reserved.id && $0.fireDate == reserved.fireDate
               && $0.isCurrentGenericRequest }) { block(today) }
        if deliveredIDs.contains(todayID) { block(today) }
        if owned.contains(where: { $0.id == todayID &&
            (todayReservation == nil || $0.fireDate != todayReservation?.fireDate) }) { block(today) }
        // Unknown own requests cannot prove today's report has not fired.
        if owned.contains(where: { !$0.isCurrentGenericRequest || $0.fireDate == nil }) { block(today) }

        var requests: [DailyNotificationReservation] = []
        if settings.isEnabled && permitted {
            for offset in 0...horizon {
                let day = calendar.date(byAdding: .day, value: offset, to: today)!
                guard day > state.blockedThrough! else { continue }
                let fire = calendar.date(bySettingHour: settings.hour, minute: settings.minute,
                                         second: 0, of: day)!
                guard fire > now else { continue }
                requests.append(DailyNotificationReservation(id: dayID(day), fireDate: fire))
                if requests.count == horizon { break }
            }
        }
        // Retain today's reservation even on cancellation/denial so re-enabling
        // cannot resurrect a possibly delivered report. Older days use the fence.
        var reservations = Dictionary(uniqueKeysWithValues: requests.map { ($0.id, $0) })
        if let todayReservation, reservations[todayID] == nil { reservations[todayID] = todayReservation }
        state.reservations = reservations.values.sorted { $0.fireDate < $1.fireDate }
        let wanted = Dictionary(uniqueKeysWithValues: requests.map { ($0.id, $0.fireDate) })
        let remove = owned.filter { request in
            !request.isCurrentGenericRequest || request.fireDate == nil || wanted[request.id] == nil
                || wanted[request.id] != request.fireDate
        }.map(\.id)
        return DailyNotificationPlan(state: state, requests: requests, removeIDs: remove)
    }
}

enum DailyNotificationError: LocalizedError {
    case invalidState, persistence, scheduling, missedTime
    var errorDescription: String? {
        switch self {
        case .invalidState, .persistence: String(localized: "通知设置无法安全读取或保存，已暂停安排。原文和账本不受影响，请稍后重试。")
        case .scheduling: String(localized: "通知安排未完成，请重试核对。为避免重复，当天可能已安排的提醒不会补发。")
        case .missedTime: String(localized: "本次提醒时间已过，今日不补发。")
        }
    }
}
