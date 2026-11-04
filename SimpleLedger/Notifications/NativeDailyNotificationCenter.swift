import Foundation
import UserNotifications

final class NativeDailyNotificationCenter: DailyNotificationCenter {
    private let center: UNUserNotificationCenter
    init(center: UNUserNotificationCenter = .current()) { self.center = center }
    func authorization() async -> DailyNotificationPermission {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .provisional: return .quiet
        case .authorized, .ephemeral:
            return settings.alertSetting == .enabled ? .allowed : .alertsDisabled
        @unknown default: return .denied
        }
    }
    func requestAuthorization() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }
    func pending() async -> [DailyNotificationPending] {
        await center.pendingNotificationRequests().filter {
            $0.identifier.hasPrefix(DailyNotificationPlan.prefix)
        }.map { request in
            let trigger = request.trigger as? UNCalendarNotificationTrigger
            let fire = trigger?.nextTriggerDate()
            let components = trigger?.dateComponents
            let correct = fire.map { request.identifier == DailyNotificationPlan.dayID($0) } == true
                && components?.year != nil && components?.month != nil && components?.day != nil
                && components?.hour != nil && components?.minute != nil && components?.second == 0
                && components?.calendar?.identifier == .gregorian
                && trigger?.repeats == false
                && trigger?.dateComponents.timeZone?.identifier == "Asia/Singapore"
                && request.content.title == DailyNotificationPlan.title
                && request.content.body == DailyNotificationPlan.body
                && request.content.userInfo["dailyFormat"] as? Int == 1
            return DailyNotificationPending(id: request.identifier, fireDate: fire,
                                            isCurrentGenericRequest: correct)
        }
    }
    func deliveredIDs() async -> Set<String> {
        Set(await center.deliveredNotifications().map(\.request.identifier))
    }
    func remove(ids: [String]) async {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // Order the subsequent additions after the notification center query.
        _ = await center.pendingNotificationRequests()
    }
    static func request(_ reservation: DailyNotificationReservation) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = DailyNotificationPlan.title
        content.body = DailyNotificationPlan.body
        content.sound = .default
        content.userInfo = ["dailyFormat": 1]
        var components = LedgerTransaction.transactionCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: reservation.fireDate)
        components.calendar = LedgerTransaction.transactionCalendar
        components.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return UNNotificationRequest(identifier: reservation.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }
    func add(_ reservation: DailyNotificationReservation) async throws {
        guard reservation.fireDate > Date.now else { throw DailyNotificationError.missedTime }
        try await center.add(Self.request(reservation))
    }
}
