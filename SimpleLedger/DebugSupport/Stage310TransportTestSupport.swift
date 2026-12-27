#if DEBUG
import Foundation

/// Test launches never schedule real notifications and never touch the user's
/// transport reminder settings. "STAGE28_PERMISSION" sets the permission.
enum Stage310TransportTestSupport {
    static func reminder() -> TransportReminder? {
        guard Stage15TestIsolation.isTestLaunch else { return nil }
        let center = TestTransportReminderCenter()
        switch ProcessInfo.processInfo.environment["STAGE28_PERMISSION"] {
        case "denied": center.permission = .denied
        case "allowed": center.permission = .allowed
        default: center.permission = .notDetermined
        }
        return TransportReminder(store: TransportReminderStore(), center: center)
    }
}

final class TestTransportReminderCenter: TransportReminderCenter {
    var permission = DailyNotificationPermission.allowed
    var requests: [String: TransportReminderRequest] = [:]
    var delivered: Set<String> = []
    var followUps: [(day: String, title: String, body: String)] = []
    var permissionRequests = 0
    var additions = 0

    func authorization() async -> DailyNotificationPermission { permission }
    func requestAuthorization() async throws {
        permissionRequests += 1
        permission = .allowed
    }
    func pending() async -> [String: TransportReminderRequest?] { requests.mapValues { $0 } }
    func deliveredIDs() async -> Set<String> { delivered }
    func removePending(_ ids: [String]) async { for id in ids { requests[id] = nil } }
    func removeDelivered(_ ids: [String]) { delivered.subtract(ids) }
    func add(_ request: TransportReminderRequest) async throws {
        additions += 1
        requests[request.id] = request
    }
    func postFollowUp(day: String, title: String, body: String) async throws {
        followUps.append((day, title, body))
        delivered.insert(TransportReminderPlan.followUpPrefix + day)
    }
}
#endif
