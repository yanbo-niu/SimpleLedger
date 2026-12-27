import Foundation
import UserNotifications

@MainActor
protocol TransportReminderCenter {
    func authorization() async -> DailyNotificationPermission
    func requestAuthorization() async throws
    func pending() async -> [String: TransportReminderRequest?]
    func deliveredIDs() async -> Set<String>
    func removePending(_ ids: [String]) async
    func removeDelivered(_ ids: [String])
    func add(_ request: TransportReminderRequest) async throws
    func postFollowUp(day: String, title: String, body: String) async throws
}

/// The user's answer to one delivered notification.
nonisolated struct TransportReminderReply: Sendable {
    enum Action: Sendable, Equatable { case open, amount(String), skip }
    let day: String
    let action: Action
    /// The same for every delivery of the same answer, different for the next one.
    let id: String

    init(day: String, action: Action, id: String) {
        self.day = day
        self.action = action
        self.id = id
    }

    /// nil when the notification is not a transport one, or was only dismissed.
    init?(_ response: UNNotificationResponse) {
        guard let day = Self.day(of: response.notification.request) else { return nil }
        switch response.actionIdentifier {
        case NativeTransportReminderCenter.amountAction:
            guard let text = (response as? UNTextInputNotificationResponse)?.userText else { return nil }
            action = .amount(text)
        case NativeTransportReminderCenter.skipAction: action = .skip
        case UNNotificationDefaultActionIdentifier: action = .open
        default: return nil
        }
        self.day = day
        id = "\(response.notification.request.identifier)@\(response.notification.date.timeIntervalSince1970)"
    }

    static func day(of request: UNNotificationRequest) -> String? {
        guard request.identifier.hasPrefix(TransportReminderPlan.prefix)
            || request.identifier.hasPrefix(TransportReminderPlan.followUpPrefix) else { return nil }
        return request.content.userInfo["day"] as? String
    }
}

final class NativeTransportReminderCenter: TransportReminderCenter {
    nonisolated static let category = "simpleledger.transport"
    nonisolated static let amountAction = "simpleledger.transport.amount"
    nonisolated static let skipAction = "simpleledger.transport.skip"
    private let center = UNUserNotificationCenter.current()

    /// Called at every launch, before a reply can arrive.
    static func registerCategory() {
        let amount = UNTextInputNotificationAction(identifier: amountAction, title: String(localized: "填写金额"),
            options: [], textInputButtonTitle: String(localized: "保存"),
            textInputPlaceholder: String(localized: "例如 3.2"))
        let skip = UNNotificationAction(identifier: skipAction, title: String(localized: "今天没坐车"), options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [amount, skip], intentIdentifiers: [])
        ])
    }

    func authorization() async -> DailyNotificationPermission { await NativeDailyNotificationCenter().authorization() }
    func requestAuthorization() async throws { try await NativeDailyNotificationCenter().requestAuthorization() }

    /// A request that cannot be read back exactly maps to nil and is replaced.
    func pending() async -> [String: TransportReminderRequest?] {
        var result: [String: TransportReminderRequest?] = [:]
        for request in await center.pendingNotificationRequests()
        where request.identifier.hasPrefix(TransportReminderPlan.prefix) {
            var value: TransportReminderRequest?
            if let day = TransportReminderReply.day(of: request),
               let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() {
                value = TransportReminderRequest(day: day, fireDate: LedgerClock.wall(fire),
                                                 title: request.content.title, body: request.content.body)
            }
            result.updateValue(value, forKey: request.identifier)
        }
        return result
    }

    func deliveredIDs() async -> Set<String> {
        Set(await center.deliveredNotifications().map(\.request.identifier))
    }

    func removePending(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // Order the subsequent additions after the removal.
        _ = await center.pendingNotificationRequests()
    }

    func removeDelivered(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func request(_ value: TransportReminderRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = value.title
        content.body = value.body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["day": value.day]
        var components = LedgerTransaction.transactionCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: value.fireDate)
        // No time zone: it fires at this clock time wherever the phone is.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LedgerClock.zone
        components.calendar = calendar
        components.timeZone = nil
        return UNNotificationRequest(identifier: value.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }

    func add(_ request: TransportReminderRequest) async throws { try await center.add(Self.request(request)) }

    func postFollowUp(day: String, title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["day": day]
        try await center.add(UNNotificationRequest(identifier: TransportReminderPlan.followUpPrefix + day,
                                                   content: content, trigger: nil))
    }
}
